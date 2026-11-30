#if os(iOS)
// Neo Notes — complete native module for OmniVox Neo
// Research and implementation handoff: October 29, 2026.
// Minimum iOS 17. Optional compilation conditions:
//   NEO_SPEECH_ANALYZER_SDK: build with iOS 26+ SDK for local SpeechAnalyzer.
//   NEO_INK_26_SDK: preserve iOS 26 stroke metadata in custom cleanup.
//   NEO_HANDWRITING_SDK: build with iOS 27+ SDK for PKStrokeRecognizer.
//   NEO_DUO_SDK: build with iOS 27.1+ SDK for actual reserved regions.
// Register NeoNotesApp(context:) in NeoAppRegistry and merge the EN/FR catalog.
// See Documentation/INTEGRATION.md for recording, speech, download and model storage hooks.
// This file intentionally contains no @main: the real Neo host owns app launch.
// The separate DemoHost Xcode project supplies a runnable local demonstration.
// Generated from Parts by build_source.py. Compile this file OR Parts, not both.
// Apple-framework compilation/device behavior must be verified in Xcode.

// MARK: - SOURCE: NNMath.swift

import Foundation

// MARK: - Offline, deterministic calculator
// No JavaScript, NSExpression, network request, or language model is used here.
// Commas between digits are decimal separators. Use ';' between function
// arguments in either language: max(1,5; 2,5) == 2,5. Thousands separators are
// deliberately unsupported. Percent is the postfix operation x / 100.

enum NNAngleMode: String, Codable, CaseIterable, Sendable {
    case radians
    case degrees
}

enum NNMathError: Error, Equatable, Sendable, LocalizedError {
    case empty
    case tooLong
    case tooComplex
    case unexpectedToken(String)
    case expected(String)
    case invalidNumber
    case undefinedVariable(String)
    case unknownFunction(String)
    case wrongArgumentCount(String)
    case divisionByZero
    case domain(String)
    case overflow
    case invalidAssignment
    case reservedName(String)
    case duplicateVariable(String)
    case cyclicDependency(String)

    /// Localize this key through the host's NeoApps string catalog. `detail`
    /// contains a variable/function/token, never an untranslated sentence.
    var messageKey: String {
        switch self {
        case .empty: return "Write a calculation."
        case .tooLong: return "This calculation is too long."
        case .tooComplex: return "This calculation is too complex."
        case .unexpectedToken: return "Unexpected symbol."
        case .expected: return "The calculation is incomplete."
        case .invalidNumber: return "Check this number."
        case .undefinedVariable: return "Define this variable first."
        case .unknownFunction: return "Unknown function."
        case .wrongArgumentCount: return "Check the function arguments."
        case .divisionByZero: return "Cannot divide by zero."
        case .domain: return "This operation has no real result."
        case .overflow: return "The result is outside the supported range."
        case .invalidAssignment: return "Use a name followed by = and a value."
        case .reservedName: return "This name is reserved."
        case .duplicateVariable: return "This variable is defined more than once."
        case .cyclicDependency: return "These variables depend on each other."
        }
    }

    var detail: String? {
        switch self {
        case .unexpectedToken(let value), .expected(let value),
             .undefinedVariable(let value), .unknownFunction(let value),
             .wrongArgumentCount(let value), .domain(let value),
             .reservedName(let value), .duplicateVariable(let value),
             .cyclicDependency(let value): return value
        default: return nil
        }
    }

    var errorDescription: String? {
        detail.map { "\(messageKey) (\($0))" } ?? messageKey
    }
}

struct NNMathLineResult: Equatable, Sendable {
    let source: String
    let value: Double?
    let variable: String?
    let error: NNMathError?
}

enum NNMathEngine {
    static let maximumCharacters = 4_096
    static let maximumTokens = 1_024
    static let maximumDepth = 64
    static let maximumLines = 512

    fileprivate static let constants: [String: Double] = [
        "pi": .pi, "e": M_E, "tau": 2 * .pi,
        "phi": (1 + Foundation.sqrt(5)) / 2
    ]

    fileprivate static let functionNames: Set<String> = [
        "sqrt", "cbrt", "abs", "sin", "cos", "tan", "cot",
        "asin", "acos", "atan", "arcsin", "arccos", "arctan",
        "sinh", "cosh", "tanh", "ln", "log", "log10", "log2",
        "exp", "floor", "ceil", "round", "sign", "min", "max", "pow"
    ]

    static func evaluate(
        _ source: String,
        variables: [String: Double] = [:],
        angleMode: NNAngleMode = .radians
    ) throws -> Double {
        let statement = try NNMathStatement(source)
        var environment: [String: Double] = [:]
        for (name, value) in variables {
            let normalizedName = name.lowercased()
            guard value.isFinite else { throw NNMathError.overflow }
            guard environment[normalizedName] == nil else {
                throw NNMathError.duplicateVariable(normalizedName)
            }
            environment[normalizedName] = value
        }
        return try statement.node.value(angleMode: angleMode, depth: 0) { name in
            if let constant = constants[name] { return constant }
            guard let value = environment[name] else {
                throw NNMathError.undefinedVariable(name)
            }
            return value
        }
    }

    /// Recalculates a whole section as one dependency graph. Definitions may
    /// precede or follow their uses; duplicate definitions and cycles are errors.
    /// Nothing from an earlier invocation is retained, preventing stale answers.
    static func recalculate(
        _ sources: [String],
        angleMode: NNAngleMode = .radians
    ) -> [NNMathLineResult] {
        guard sources.count <= maximumLines else {
            return sources.map {
                NNMathLineResult(source: $0, value: nil, variable: nil, error: .tooComplex)
            }
        }
        var statements: [NNMathStatement?] = []
        var errors: [NNMathError?] = []
        var definitions: [String: [Int]] = [:]
        for (index, source) in sources.enumerated() {
            do {
                let statement = try NNMathStatement(source)
                statements.append(statement)
                errors.append(nil)
                if let name = statement.variable {
                    definitions[name, default: []].append(index)
                }
            } catch let error as NNMathError {
                statements.append(nil)
                errors.append(error)
            } catch {
                statements.append(nil)
                errors.append(.invalidAssignment)
            }
        }
        for (name, indices) in definitions where indices.count > 1 {
            for index in indices { errors[index] = .duplicateVariable(name) }
        }

        // 0 = unseen, 1 = active recursion stack, 2 = completed.
        var states = Array(repeating: UInt8(0), count: sources.count)
        var values = Array<Double?>(repeating: nil, count: sources.count)

        func resolve(_ index: Int, depth: Int) throws -> Double {
            guard depth <= maximumDepth else { throw NNMathError.tooComplex }
            if let error = errors[index] { throw error }
            if states[index] == 2, let result = values[index] { return result }
            if states[index] == 1 {
                throw NNMathError.cyclicDependency(statements[index]?.variable ?? "")
            }
            guard let statement = statements[index] else { throw NNMathError.empty }
            states[index] = 1
            do {
                let value = try statement.node.value(angleMode: angleMode, depth: 0) { name in
                    if let constant = constants[name] { return constant }
                    guard let indices = definitions[name], let target = indices.first else {
                        throw NNMathError.undefinedVariable(name)
                    }
                    guard indices.count == 1 else { throw NNMathError.duplicateVariable(name) }
                    return try resolve(target, depth: depth + 1)
                }
                values[index] = value
                states[index] = 2
                return value
            } catch let error as NNMathError {
                errors[index] = error
                states[index] = 2
                throw error
            } catch {
                errors[index] = .invalidAssignment
                states[index] = 2
                throw NNMathError.invalidAssignment
            }
        }

        for index in sources.indices { _ = try? resolve(index, depth: 0) }
        return sources.indices.map { index in
            NNMathLineResult(
                source: sources[index], value: values[index],
                variable: statements[index]?.variable, error: errors[index]
            )
        }
    }

    static func format(_ value: Double, locale: Locale = .current) -> String {
        guard value.isFinite else { return "—" }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.usesGroupingSeparator = false
        formatter.usesSignificantDigits = true
        formatter.minimumSignificantDigits = 1
        formatter.maximumSignificantDigits = 12
        let magnitude = abs(value)
        formatter.numberStyle = (magnitude >= 1e12 || (magnitude > 0 && magnitude < 1e-7))
            ? .scientific : .decimal
        return formatter.string(from: NSNumber(value: value == 0 ? 0 : value)) ?? String(value)
    }

    fileprivate static func finite(_ value: Double) throws -> Double {
        guard value.isFinite else { throw NNMathError.overflow }
        return value == 0 ? 0 : value
    }

    fileprivate static func isName(_ source: String) -> Bool {
        guard let first = source.first, first.isLetter || first == "_" else { return false }
        return source.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

private struct NNMathStatement {
    let variable: String?
    let node: NNMathNode

    init(_ source: String) throws {
        guard source.count <= NNMathEngine.maximumCharacters else { throw NNMathError.tooLong }
        var expression = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty else { throw NNMathError.empty }
        if expression.last == "=" {
            expression.removeLast()
            expression = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !expression.isEmpty else { throw NNMathError.empty }
        let pieces = expression.split(separator: "=", omittingEmptySubsequences: false)
        guard pieces.count <= 2 else { throw NNMathError.invalidAssignment }
        if pieces.count == 2 {
            let name = pieces[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard NNMathEngine.isName(name) else { throw NNMathError.invalidAssignment }
            guard NNMathEngine.constants[name] == nil,
                  !NNMathEngine.functionNames.contains(name) else {
                throw NNMathError.reservedName(name)
            }
            variable = name
            expression = String(pieces[1])
            guard !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NNMathError.invalidAssignment
            }
        } else {
            variable = nil
        }
        var lexer = NNMathLexer(expression)
        var parser = NNMathParser(tokens: try lexer.scan())
        node = try parser.parse()
    }
}

private enum NNMathToken: Equatable {
    case number(Double)
    case name(String)
    case plus, minus, multiply, divide, power, percent, factorial, root
    case left, right, separator, end

    var label: String {
        switch self {
        case .number(let value): return String(value)
        case .name(let value): return value
        case .plus: return "+"
        case .minus: return "−"
        case .multiply: return "×"
        case .divide: return "÷"
        case .power: return "^"
        case .percent: return "%"
        case .factorial: return "!"
        case .root: return "√"
        case .left: return "("
        case .right: return ")"
        case .separator: return ";"
        case .end: return "…"
        }
    }

    var beginsImplicitProduct: Bool {
        switch self {
        case .number, .name, .left, .root: return true
        default: return false
        }
    }
}

private struct NNMathLexer {
    private let characters: [Character]
    private var cursor = 0

    init(_ source: String) {
        // These are exact mathematical glyph mappings, not OCR guesses: in
        // particular, letters O/l/x are never silently changed to 0/1/×.
        let normalized = source
            .replacingOccurrences(of: "²", with: "^2")
            .replacingOccurrences(of: "³", with: "^3")
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "τ", with: "tau")
            .replacingOccurrences(of: "φ", with: "phi")
        characters = Array(normalized)
    }

    private var current: Character? { cursor < characters.count ? characters[cursor] : nil }

    private func isDigit(_ character: Character) -> Bool {
        character >= "0" && character <= "9"
    }

    mutating func scan() throws -> [NNMathToken] {
        var tokens: [NNMathToken] = []
        while let character = current {
            if character.isWhitespace { cursor += 1; continue }
            guard tokens.count < NNMathEngine.maximumTokens else { throw NNMathError.tooComplex }
            let token: NNMathToken
            if isDigit(character) || character == "." || character == "," {
                token = .number(try readNumber())
                if case .number = tokens.last { throw NNMathError.unexpectedToken(token.label) }
            } else if character.isLetter || character == "_" {
                let start = cursor
                cursor += 1
                while let next = current, next.isLetter || isDigit(next) || next == "_" {
                    cursor += 1
                }
                token = .name(String(characters[start..<cursor]).lowercased())
            } else {
                cursor += 1
                switch character {
                case "+": token = .plus
                case "-", "−", "–": token = .minus
                case "*", "×", "·", "⋅": token = .multiply
                case "/", "÷": token = .divide
                case "^": token = .power
                case "%": token = .percent
                case "!": token = .factorial
                case "√": token = .root
                case "(", "[": token = .left
                case ")", "]": token = .right
                case ";": token = .separator
                default: throw NNMathError.unexpectedToken(String(character))
                }
            }
            tokens.append(token)
        }
        tokens.append(.end)
        return tokens
    }

    private mutating func readNumber() throws -> Double {
        var text = ""
        var foundDecimal = false
        var digitCount = 0
        while let next = current {
            if isDigit(next) {
                text.append(next)
                digitCount += 1
                cursor += 1
            } else if next == "." || next == "," {
                guard !foundDecimal else { throw NNMathError.invalidNumber }
                foundDecimal = true
                text.append(".")
                cursor += 1
            } else {
                break
            }
        }
        guard digitCount > 0 else { throw NNMathError.invalidNumber }
        // Consume 'e' only when it really starts a scientific exponent.
        if let next = current, next == "e" || next == "E" {
            var lookahead = cursor + 1
            if lookahead < characters.count,
               characters[lookahead] == "+" || characters[lookahead] == "-" {
                lookahead += 1
            }
            if lookahead < characters.count, isDigit(characters[lookahead]) {
                text.append("e")
                cursor += 1
                if let sign = current, sign == "+" || sign == "-" {
                    text.append(sign)
                    cursor += 1
                }
                while let digit = current, isDigit(digit) {
                    text.append(digit)
                    cursor += 1
                }
            }
        }
        guard let value = Double(text) else { throw NNMathError.invalidNumber }
        return try NNMathEngine.finite(value)
    }
}

private struct NNMathParser {
    let tokens: [NNMathToken]
    private var position = 0
    private var nodes = 0

    init(tokens: [NNMathToken]) { self.tokens = tokens }
    private var current: NNMathToken { tokens[position] }

    private mutating func advance() { if position < tokens.count - 1 { position += 1 } }

    mutating func parse() throws -> NNMathNode {
        let result = try sum(depth: 0)
        guard current == .end else { throw NNMathError.unexpectedToken(current.label) }
        return result
    }

    private mutating func counted(_ value: NNMathNode, depth: Int) throws -> NNMathNode {
        nodes += 1
        guard nodes <= NNMathEngine.maximumTokens, depth <= NNMathEngine.maximumDepth else {
            throw NNMathError.tooComplex
        }
        return value
    }

    private mutating func sum(depth: Int) throws -> NNMathNode {
        var left = try product(depth: depth)
        while current == .plus || current == .minus {
            let operation = current
            advance()
            let right = try product(depth: depth)
            left = try counted(.binary(operation, left, right), depth: depth)
        }
        return left
    }

    private mutating func product(depth: Int) throws -> NNMathNode {
        var left = try unary(depth: depth)
        while current == .multiply || current == .divide || current.beginsImplicitProduct {
            let operation: NNMathToken
            if current == .multiply || current == .divide {
                operation = current
                advance()
            } else {
                operation = .multiply
            }
            let right = try unary(depth: depth)
            left = try counted(.binary(operation, left, right), depth: depth)
        }
        return left
    }

    private mutating func unary(depth: Int) throws -> NNMathNode {
        guard depth <= NNMathEngine.maximumDepth else { throw NNMathError.tooComplex }
        if current == .plus || current == .minus || current == .root {
            let operation = current
            advance()
            let child = try unary(depth: depth + 1)
            return try counted(.unary(operation, child), depth: depth)
        }
        return try power(depth: depth)
    }

    private mutating func power(depth: Int) throws -> NNMathNode {
        let left = try postfix(depth: depth)
        if current == .power {
            advance()
            // Unary on the RHS permits 2^-3; recursive powers bind to the
            // right, while -2^2 is -(2^2), not (-2)^2.
            let right = try unary(depth: depth + 1)
            return try counted(.binary(.power, left, right), depth: depth)
        }
        return left
    }

    private mutating func postfix(depth: Int) throws -> NNMathNode {
        var value = try primary(depth: depth)
        while current == .factorial || current == .percent {
            let operation = current
            advance()
            value = try counted(.postfix(operation, value), depth: depth)
        }
        return value
    }

    private mutating func primary(depth: Int) throws -> NNMathNode {
        guard depth <= NNMathEngine.maximumDepth else { throw NNMathError.tooComplex }
        switch current {
        case .number(let number):
            advance()
            return try counted(.number(number), depth: depth)
        case .name(let name):
            advance()
            if current == .left, NNMathEngine.functionNames.contains(name) {
                advance()
                var arguments: [NNMathNode] = []
                if current != .right {
                    arguments.append(try sum(depth: depth + 1))
                    while current == .separator {
                        advance()
                        guard arguments.count < 32 else { throw NNMathError.tooComplex }
                        arguments.append(try sum(depth: depth + 1))
                    }
                }
                guard current == .right else { throw NNMathError.expected(")") }
                advance()
                return try counted(.call(name, arguments), depth: depth)
            }
            if NNMathEngine.functionNames.contains(name) { throw NNMathError.expected("(") }
            return try counted(.variable(name), depth: depth)
        case .left:
            advance()
            let value = try sum(depth: depth + 1)
            guard current == .right else { throw NNMathError.expected(")") }
            advance()
            return value
        case .end: throw NNMathError.expected("…")
        default: throw NNMathError.unexpectedToken(current.label)
        }
    }
}

private indirect enum NNMathNode {
    case number(Double)
    case variable(String)
    case unary(NNMathToken, NNMathNode)
    case binary(NNMathToken, NNMathNode, NNMathNode)
    case postfix(NNMathToken, NNMathNode)
    case call(String, [NNMathNode])

    func value(
        angleMode: NNAngleMode,
        depth: Int,
        resolve: (String) throws -> Double
    ) throws -> Double {
        guard depth <= NNMathEngine.maximumDepth else { throw NNMathError.tooComplex }
        func child(_ node: NNMathNode) throws -> Double {
            try node.value(angleMode: angleMode, depth: depth + 1, resolve: resolve)
        }
        let result: Double
        switch self {
        case .number(let number): result = number
        case .variable(let name): result = try resolve(name)
        case .unary(let operation, let node):
            let x = try child(node)
            switch operation {
            case .plus: result = x
            case .minus: result = -x
            case .root:
                guard x >= 0 else { throw NNMathError.domain("√") }
                result = Foundation.sqrt(x)
            default: throw NNMathError.unexpectedToken(operation.label)
            }
        case .binary(let operation, let lhs, let rhs):
            let x = try child(lhs)
            let y = try child(rhs)
            switch operation {
            case .plus: result = x + y
            case .minus: result = x - y
            case .multiply: result = x * y
            case .divide:
                guard y != 0 else { throw NNMathError.divisionByZero }
                result = x / y
            case .power: result = try Self.power(x, y)
            default: throw NNMathError.unexpectedToken(operation.label)
            }
        case .postfix(let operation, let node):
            let x = try child(node)
            switch operation {
            case .percent: result = x / 100
            case .factorial:
                guard x >= 0, x.rounded(.towardZero) == x else { throw NNMathError.domain("!") }
                guard x <= 170 else { throw NNMathError.overflow }
                var factorial = 1.0
                if x >= 2 { for n in 2...Int(x) { factorial *= Double(n) } }
                result = factorial
            default: throw NNMathError.unexpectedToken(operation.label)
            }
        case .call(let name, let arguments):
            let values = try arguments.map { try child($0) }
            result = try Self.function(name, values: values, angleMode: angleMode)
        }
        return try NNMathEngine.finite(result)
    }

    private static func power(_ x: Double, _ y: Double) throws -> Double {
        guard abs(y) <= 10_000 else { throw NNMathError.tooComplex }
        if x == 0 && y < 0 { throw NNMathError.divisionByZero }
        if x == 0 && y == 0 { throw NNMathError.domain("0^0") }
        if x < 0 && y.rounded(.towardZero) != y { throw NNMathError.domain("^") }
        return try NNMathEngine.finite(Foundation.pow(x, y))
    }

    private static func function(
        _ name: String,
        values: [Double],
        angleMode: NNAngleMode
    ) throws -> Double {
        if name == "min" || name == "max" {
            guard values.count >= 2 else { throw NNMathError.wrongArgumentCount(name) }
            return name == "min" ? values.min()! : values.max()!
        }
        if name == "pow" {
            guard values.count == 2 else { throw NNMathError.wrongArgumentCount(name) }
            return try power(values[0], values[1])
        }
        if name == "log", values.count == 2 {
            let x = values[0], base = values[1]
            guard x > 0, base > 0, base != 1 else { throw NNMathError.domain(name) }
            return Foundation.log(x) / Foundation.log(base)
        }
        guard values.count == 1, let x = values.first else {
            throw NNMathError.wrongArgumentCount(name)
        }
        let radians = angleMode == .degrees ? x * (.pi / 180) : x
        func outputAngle(_ value: Double) -> Double {
            angleMode == .degrees ? value * (180 / .pi) : value
        }
        switch name {
        case "sqrt":
            guard x >= 0 else { throw NNMathError.domain(name) }
            return Foundation.sqrt(x)
        case "cbrt": return Foundation.cbrt(x)
        case "abs": return abs(x)
        case "sin": return Foundation.sin(radians)
        case "cos": return Foundation.cos(radians)
        case "tan":
            guard abs(Foundation.cos(radians)) > 1e-14 else { throw NNMathError.domain(name) }
            return Foundation.tan(radians)
        case "cot":
            guard abs(Foundation.sin(radians)) > 1e-14 else { throw NNMathError.domain(name) }
            return Foundation.cos(radians) / Foundation.sin(radians)
        case "asin", "arcsin":
            guard (-1...1).contains(x) else { throw NNMathError.domain(name) }
            return outputAngle(Foundation.asin(x))
        case "acos", "arccos":
            guard (-1...1).contains(x) else { throw NNMathError.domain(name) }
            return outputAngle(Foundation.acos(x))
        case "atan", "arctan": return outputAngle(Foundation.atan(x))
        case "sinh": return Foundation.sinh(x)
        case "cosh": return Foundation.cosh(x)
        case "tanh": return Foundation.tanh(x)
        case "ln":
            guard x > 0 else { throw NNMathError.domain(name) }
            return Foundation.log(x)
        case "log", "log10":
            guard x > 0 else { throw NNMathError.domain(name) }
            return Foundation.log10(x)
        case "log2":
            guard x > 0 else { throw NNMathError.domain(name) }
            return Foundation.log2(x)
        case "exp": return Foundation.exp(x)
        case "floor": return Foundation.floor(x)
        case "ceil": return Foundation.ceil(x)
        case "round": return x.rounded()
        case "sign": return x == 0 ? 0 : (x > 0 ? 1 : -1)
        default: throw NNMathError.unknownFunction(name)
        }
    }
}


// MARK: - SOURCE: NNInkCleanup.swift

import Foundation

/// A small geometric adjustment to newly completed strokes. This does not
/// recognize words, replace handwriting with a font, or correct spelling.
enum NNInkCleanupMode: String, Codable, CaseIterable {
    case off, gentle, steady

    /// Bounds are in the viewport's UIKit points, independent of notebook zoom.
    var maximumDisplacement: CGFloat {
        switch self {
        case .off: return 0
        case .gentle: return 0.35
        case .steady: return 0.70
        }
    }
}

/// Foundation-only geometry; keep this separate from PencilKit for executable
/// tests. It changes no point count or ordering and never resamples timestamps.
enum NNInkGeometryCleanup {
    static let maximumPointCount = 32_768

    static func smooth(_ points: [CGPoint], mode: NNInkCleanupMode) -> [CGPoint] {
        guard mode != .off, points.count >= 7, points.count <= maximumPointCount,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
                  abs($0.x) <= 100_000_000 && abs($0.y) <= 100_000_000 }) else { return points }

        var distances = [CGFloat](repeating: 0, count: points.count)
        var minX = points[0].x, maxX = points[0].x
        var minY = points[0].y, maxY = points[0].y
        for index in 1..<points.count {
            distances[index] = distances[index - 1] + distance(points[index - 1], points[index])
            minX = min(minX, points[index].x); maxX = max(maxX, points[index].x)
            minY = min(minY, points[index].y); maxY = max(maxY, points[index].y)
        }
        let total = distances[distances.count - 1]
        // Preserve dots, decimal points, short accents, and very small loops.
        guard total.isFinite, total >= 8, hypot(maxX - minX, maxY - minY) >= 5 else { return points }

        // Detect a deliberate bend using a spatial neighbourhood, not a fixed
        // number of samples. Sampling density varies with writing speed.
        // Protect a short span on BOTH sides of each corner or reversal.
        let cornerRadius: CGFloat = 3
        let protectedRadius: CGFloat = 2.5
        var protection = [Int](repeating: 0, count: points.count + 1)
        for index in 1..<(points.count - 1) {
            let position = distances[index]
            guard position >= cornerRadius, total - position >= cornerRadius else { continue }
            let before = sample(points, distances: distances, at: position - cornerRadius)
            let after = sample(points, distances: distances, at: position + cornerRadius)
            let incoming = CGPoint(x: points[index].x - before.x, y: points[index].y - before.y)
            let outgoing = CGPoint(x: after.x - points[index].x, y: after.y - points[index].y)
            let lengths = hypot(incoming.x, incoming.y) * hypot(outgoing.x, outgoing.y)
            let cosine = lengths > 0.000001
                ? (incoming.x * outgoing.x + incoming.y * outgoing.y) / lengths : -1
            if cosine < 0.573576436 { // turn greater than 55 degrees, including a reversal
                let first = lowerBound(distances, position - protectedRadius)
                let last = upperBound(distances, position + protectedRadius)
                protection[first] += 1
                protection[last] -= 1
            }
        }

        let radius: CGFloat = mode == .gentle ? 1.25 : 2.0
        let strength: CGFloat = mode == .gentle ? 0.45 : 0.65
        var result = points
        var protectedCount = 0
        // A single, bounded pass reduces small side-to-side wobble. Project the
        // correction onto the local NORMAL so timing does not drift along the
        // stroke. Keep endpoint samples and neighbouring endpoint samples exact.
        for index in points.indices {
            protectedCount += protection[index]
            let position = distances[index]
            guard index >= 2, index < points.count - 2, protectedCount == 0,
                  position >= cornerRadius, total - position >= cornerRadius,
                  distance(points[index - 1], points[index]) > 0.000001,
                  distance(points[index], points[index + 1]) > 0.000001 else { continue }
            let before = sample(points, distances: distances, at: position - radius)
            let after = sample(points, distances: distances, at: position + radius)
            let nearBefore = sample(points, distances: distances, at: position - radius * 0.5)
            let nearAfter = sample(points, distances: distances, at: position + radius * 0.5)
            let dx = after.x - before.x, dy = after.y - before.y
            let chord = hypot(dx, dy)
            guard chord > 0.000001 else { continue }
            let normal = CGPoint(x: -dy / chord, y: dx / chord)
            // Two spatial scales avoid a single sampling radius accidentally
            // aligning with a repeated tremor and leaving it untouched.
            let midpoint = CGPoint(x: (before.x + after.x) * 0.2 + (nearBefore.x + nearAfter.x) * 0.3,
                                   y: (before.y + after.y) * 0.2 + (nearBefore.y + nearAfter.y) * 0.3)
            let towardChord = (midpoint.x - points[index].x) * normal.x +
                (midpoint.y - points[index].y) * normal.y
            let fade = min(1, min(position, total - position) / 6)
            let cap = mode.maximumDisplacement * fade
            let displacement = min(cap, max(-cap, towardChord * strength * fade))
            // Avoid reconstructing compressed PencilKit points for roundoff.
            guard abs(displacement) > 0.0001 else { continue }
            result[index] = CGPoint(x: points[index].x + normal.x * displacement,
                                    y: points[index].y + normal.y * displacement)
        }
        return result
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private static func lowerBound(_ values: [CGFloat], _ value: CGFloat) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func upperBound(_ values: [CGFloat], _ value: CGFloat) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle] <= value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func sample(_ points: [CGPoint], distances: [CGFloat], at value: CGFloat) -> CGPoint {
        let upper = upperBound(distances, value)
        if upper == 0 { return points[0] }
        if upper >= points.count { return points[points.count - 1] }
        let lower = upper - 1
        let length = distances[upper] - distances[lower]
        guard length > 0 else { return points[lower] }
        let amount = (value - distances[lower]) / length
        return CGPoint(x: points[lower].x + (points[upper].x - points[lower].x) * amount,
                       y: points[lower].y + (points[upper].y - points[lower].y) * amount)
    }
}

#if canImport(UIKit) && canImport(PencilKit)
import UIKit
import PencilKit

enum NNPencilInkCleanup {
    /// Do not rebuild points while dropping fields introduced by a newer SDK.
    /// A 27 SDK build enables NEO_HANDWRITING_SDK or NEO_DUO_SDK; a 26 SDK build
    /// enables NEO_INK_26_SDK. Basic 17/18 SDK builds remain supported.
    static var isSupportedRuntime: Bool {
        #if NEO_HANDWRITING_SDK || NEO_DUO_SDK
        if #available(iOS 28.0, *) { return false }
        #elseif NEO_INK_26_SDK
        if #available(iOS 27.0, *) { return false }
        #else
        if #available(iOS 26.0, *) { return false }
        #endif
        return true
    }

    /// Returns nil when no geometry changes. Only the canvas's completed-new-
    /// stroke transaction calls this; never apply it to restored or erased ink.
    static func cleaned(_ original: PKStroke, mode: NNInkCleanupMode) -> PKStroke? {
        guard mode != .off, isSupportedRuntime, original.mask == nil,
              original.path.count >= 7,
              original.path.count <= NNInkGeometryCleanup.maximumPointCount else { return nil }

        let transform = original.transform
        let components = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty]
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard components.allSatisfy({ $0.isFinite }), determinant.isFinite,
              abs(determinant) > 0.00000001 else { return nil }
        let inverse = transform.inverted()
        let sourcePoints = Array(original.path)
        // Newly drawn paths are in viewport coordinates. Respect any stroke
        // transform as well, so the cap stays in screen points at every zoom.
        let screenPoints = sourcePoints.map { $0.location.applying(transform) }
        let cleanedPoints = NNInkGeometryCleanup.smooth(screenPoints, mode: mode)
        guard cleanedPoints != screenPoints else { return nil }
        var replacement = sourcePoints
        for index in sourcePoints.indices where cleanedPoints[index] != screenPoints[index] {
            let location = cleanedPoints[index].applying(inverse)
            guard location.x.isFinite, location.y.isFinite else { return nil }
            replacement[index] = copying(sourcePoints[index], location: location)
        }
        var result = original
        // Copying the PKStroke preserves ink, randomSeed, transform, and its
        // rendering metadata. The changed geometry gets a NEW path identity;
        // Apple's path identity contract forbids reusing an ID for new points.
        result.path = PKStrokePath(controlPoints: replacement, creationDate: original.path.creationDate)
        return result
    }

    private static func copying(_ point: PKStrokePoint, location: CGPoint) -> PKStrokePoint {
        #if NEO_HANDWRITING_SDK || NEO_DUO_SDK
        if #available(iOS 27.0, *) {
            return PKStrokePoint(location: location, timeOffset: point.timeOffset,
                                 size: point.size, opacity: point.opacity, force: point.force,
                                 azimuth: point.azimuth, altitude: point.altitude,
                                 secondaryScale: point.secondaryScale, threshold: point.threshold,
                                 lateralJitter: point.lateralJitter)
        }
        #endif
        #if NEO_HANDWRITING_SDK || NEO_DUO_SDK || NEO_INK_26_SDK
        if #available(iOS 26.0, *) {
            return PKStrokePoint(location: location, timeOffset: point.timeOffset,
                                 size: point.size, opacity: point.opacity, force: point.force,
                                 azimuth: point.azimuth, altitude: point.altitude,
                                 secondaryScale: point.secondaryScale, threshold: point.threshold)
        }
        #endif
        return PKStrokePoint(location: location, timeOffset: point.timeOffset,
                             size: point.size, opacity: point.opacity, force: point.force,
                             azimuth: point.azimuth, altitude: point.altitude,
                             secondaryScale: point.secondaryScale)
    }
}
#endif


// MARK: - SOURCE: NNCanvas.swift

// MARK: - Virtual ink canvas (UIKit + PencilKit, iOS 17+)
// The paper has no page boundary. Numerical limits are explicit: 24 zoom octaves
// and world coordinates within ±1e12 points. This is not mathematical infinity.
// Each stroke keeps a small, local PencilKit drawing and a Double world anchor.
// Only intersecting strokes are projected into the viewport-sized PKCanvasView.
// No PKToolPicker is created; the app owns its compact tool dock.

import SwiftUI
import UIKit
import PencilKit

struct NNViewport: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var scale: Double = 1

    static let minimumScale = 1.0 / 4096.0
    static let maximumScale = 4096.0
    static let maximumCoordinate = 1_000_000_000_000.0

    var sanitized: NNViewport {
        NNViewport(
            x: x.isFinite ? min(Self.maximumCoordinate, max(-Self.maximumCoordinate, x)) : 0,
            y: y.isFinite ? min(Self.maximumCoordinate, max(-Self.maximumCoordinate, y)) : 0,
            scale: scale.isFinite ? min(Self.maximumScale, max(Self.minimumScale, scale)) : 1
        )
    }

    // Export may need a wider scale than interactive navigation (for example,
    // fitting distant bookmarks into one overview). Only input/navigation uses
    // sanitized; geometry retains any finite, positive rendering scale.
    fileprivate var forGeometry: NNViewport {
        NNViewport(x: x.isFinite ? x : 0, y: y.isFinite ? y : 0,
                   scale: scale.isFinite && scale > 0 ? scale : 1)
    }

    func worldPoint(from point: CGPoint, in size: CGSize) -> CGPoint {
        let camera = forGeometry
        return CGPoint(x: camera.x + Double(point.x - size.width / 2) / camera.scale,
                       y: camera.y + Double(point.y - size.height / 2) / camera.scale)
    }

    func screenPoint(from point: CGPoint, in size: CGSize) -> CGPoint {
        let camera = forGeometry
        return CGPoint(x: (Double(point.x) - camera.x) * camera.scale + Double(size.width / 2),
                       y: (Double(point.y) - camera.y) * camera.scale + Double(size.height / 2))
    }

    func screenRect(x: Double, y: Double, width: Double, height: Double, in size: CGSize) -> CGRect {
        let origin = screenPoint(from: CGPoint(x: x, y: y), in: size)
        return CGRect(x: origin.x, y: origin.y,
                      width: width * forGeometry.scale, height: height * forGeometry.scale)
    }

    func worldRect(for size: CGSize, padding: CGFloat = 0) -> CGRect {
        let origin = worldPoint(from: CGPoint(x: -padding, y: -padding), in: size)
        let camera = forGeometry
        return CGRect(x: origin.x, y: origin.y,
                      width: Double(size.width + 2 * padding) / camera.scale,
                      height: Double(size.height + 2 * padding) / camera.scale)
    }
}

struct NNInkRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var originX: Double
    var originY: Double
    var worldPerPoint: Double
    var width: Double
    var height: Double
    var data: Data

    var worldBounds: CGRect {
        CGRect(x: originX, y: originY,
               width: max(0, width * worldPerPoint),
               height: max(0, height * worldPerPoint))
    }

    var isGeometricallyValid: Bool {
        let worldWidth = width * worldPerPoint
        let worldHeight = height * worldPerPoint
        return originX.isFinite && originY.isFinite && worldPerPoint.isFinite && worldPerPoint > 0 &&
            width.isFinite && height.isFinite && width >= 0 && height >= 0 &&
            worldWidth.isFinite && worldHeight.isFinite &&
            worldWidth <= NNViewport.maximumCoordinate * 2 && worldHeight <= NNViewport.maximumCoordinate * 2 &&
            abs(originX) <= NNViewport.maximumCoordinate && abs(originY) <= NNViewport.maximumCoordinate
    }

    /// Preserve PencilKit's opaque format. Never attempt to decode its binary layout.
    static func capture(_ stroke: PKStroke, viewport: NNViewport, size: CGSize) -> NNInkRecord? {
        let drawing = PKDrawing(strokes: [stroke])
        let bounds = drawing.bounds
        guard !bounds.isNull, !bounds.isInfinite,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let anchor = viewport.worldPoint(from: bounds.origin, in: size)
        guard abs(Double(anchor.x)) <= NNViewport.maximumCoordinate,
              abs(Double(anchor.y)) <= NNViewport.maximumCoordinate else { return nil }
        let local = drawing.transformed(using: CGAffineTransform(translationX: -bounds.minX,
                                                                  y: -bounds.minY))
        return NNInkRecord(originX: Double(anchor.x), originY: Double(anchor.y),
                           worldPerPoint: 1 / viewport.sanitized.scale,
                           width: Double(bounds.width), height: Double(bounds.height),
                           data: local.dataRepresentation())
    }

    func projected(_ drawing: PKDrawing, viewport: NNViewport, size: CGSize) -> PKDrawing? {
        guard isGeometricallyValid else { return nil }
        let camera = viewport.forGeometry
        let factor = worldPerPoint * camera.scale
        let tx = (originX - camera.x) * camera.scale + Double(size.width / 2)
        let ty = (originY - camera.y) * camera.scale + Double(size.height / 2)
        guard factor.isFinite, tx.isFinite, ty.isFinite else { return nil }
        return drawing.transformed(using: CGAffineTransform(a: factor, b: 0, c: 0, d: factor,
                                                             tx: tx, ty: ty))
    }
}

struct NNInkState: Codable, Equatable {
    var id: UUID = UUID()
    var records: [NNInkRecord] = []
    var viewport: NNViewport = NNViewport()
    var revision: Int = 0
}

// MARK: Portable canvas allocation policy
// These budgets apply to derived display data, never to the stored notebook.
enum NNCanvasMemoryPolicy {
    static let decodedByteLimit = 24 * 1024 * 1024
    static let decodedEntryLimit = 2_048
    static let nativeArchiveLimit = 8 * 1024 * 1024
    static let nativeRecordLimit = 4_000
    static let nativePointLimit = 150_000
    static let nativeExtentLimit = 8_192.0
    static let previewPixelLimit = 3_145_728.0

    static func requiresPreview(recordCount: Int, archiveBytes: Int, projectedExtent: Double) -> Bool {
        recordCount > nativeRecordLimit || archiveBytes > nativeArchiveLimit ||
            !projectedExtent.isFinite || projectedExtent > nativeExtentLimit
    }

    static func rasterScale(size: CGSize, requested: CGFloat, maximumPixels: Double = previewPixelLimit) -> CGFloat {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              requested.isFinite, requested > 0, maximumPixels.isFinite, maximumPixels >= 1 else { return 0 }
        let area = Double(size.width) * Double(size.height)
        guard area.isFinite, area > 0 else { return 0 }
        return min(requested, CGFloat(sqrt(maximumPixels / area)), 4_096 / max(size.width, size.height))
    }
}

/// Unlike NSCache's advisory cost limit, this container enforces its limit
/// before retaining a value. Entries outside the active viewport are evicted.
struct NNBoundedDisplayCache<Key: Hashable, Value> {
    private struct Entry { var value: Value; var cost: Int; var used: UInt64 }
    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0
    private(set) var totalCost = 0
    let costLimit: Int
    let countLimit: Int
    var count: Int { entries.count }
    init(costLimit: Int, countLimit: Int) { self.costLimit = max(0, costLimit); self.countLimit = max(0, countLimit) }

    mutating func value(for key: Key) -> Value? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1; entry.used = clock; entries[key] = entry
        return entry.value
    }
    mutating func insert(_ value: Value, for key: Key, cost: Int) {
        remove(key)
        guard cost >= 0, cost <= costLimit, countLimit > 0 else { return }
        while !entries.isEmpty && (entries.count >= countLimit || totalCost > costLimit - cost) {
            guard let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key else { break }
            remove(oldest)
        }
        clock &+= 1; entries[key] = Entry(value: value, cost: cost, used: clock); totalCost += cost
    }
    mutating func retainOnly(_ keys: Set<Key>) {
        for key in Array(entries.keys) where !keys.contains(key) { remove(key) }
    }
    mutating func remove(_ key: Key) {
        if let entry = entries.removeValue(forKey: key) { totalCost -= entry.cost }
    }
    mutating func removeAll() { entries = [:]; totalCost = 0 }
}
// MARK: End portable canvas allocation policy

enum NNTool: String, Codable, CaseIterable, Identifiable {
    case pen, pencil, marker, monoline, fountainPen, watercolor, crayon
    case eraser, bitmapEraser, lasso, navigate
    case line, rectangle, ellipse, arrow

    var id: String { rawValue }
    var isShape: Bool { [.line, .rectangle, .ellipse, .arrow].contains(self) }
    var isInk: Bool { [.pen, .pencil, .marker, .monoline, .fountainPen, .watercolor, .crayon].contains(self) }

    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .pencil: return "pencil"
        case .marker: return "highlighter"
        case .monoline: return "pencil.line"
        case .fountainPen: return "paintbrush.pointed"
        case .watercolor: return "paintbrush"
        case .crayon: return "pencil.tip.crop.circle"
        case .eraser, .bitmapEraser: return "eraser"
        case .lasso: return "lasso"
        case .navigate: return "hand.draw"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        }
    }
}

struct NNCanvasStyle {
    var tool: NNTool = .pen
    var color: UIColor = .label
    var width: CGFloat = 3
    var opacity: CGFloat = 1
    var fingerDrawing: Bool = false
    var ruler: Bool = false
    var readOnly: Bool = false
    var cleanupMode: NNInkCleanupMode = .off
    var paperBounds: NNPaperBounds? = nil

    func isEquivalent(to other: NNCanvasStyle) -> Bool {
        tool == other.tool && color.isEqual(other.color) && width == other.width &&
        opacity == other.opacity && fingerDrawing == other.fingerDrawing &&
        ruler == other.ruler && readOnly == other.readOnly && cleanupMode == other.cleanupMode &&
        paperBounds == other.paperBounds
    }

    func pencilKitTool() -> any PKTool {
        if tool == .eraser { return PKEraserTool(.vector) }
        if tool == .bitmapEraser { return PKEraserTool(.bitmap, width: max(2, width * 5)) }
        if tool == .lasso { return PKLassoTool() }
        let ink: PKInkingTool.InkType
        switch tool {
        case .pencil: ink = .pencil
        case .marker: ink = .marker
        case .monoline: ink = .monoline
        case .fountainPen: ink = .fountainPen
        case .watercolor: ink = .watercolor
        case .crayon: ink = .crayon
        default: ink = .pen
        }
        let range = ink.validWidthRange
        let clampedWidth = min(range.upperBound, max(range.lowerBound, width))
        return PKInkingTool(ink, color: color.withAlphaComponent(min(1, max(0.02, opacity))),
                            width: clampedWidth)
    }
}

enum NNCanvasAction {
    case undo, redo, home, fit, zoomIn, zoomOut
    case clearSelection, deleteSelection, clear
    case fitRect(CGRect)
    case goTo(NNViewport)
    /// Incoming drawing uses the current viewport's point coordinates.
    case insertDrawing(PKDrawing)
}

struct NNCanvasCommand {
    var id: UUID = UUID()
    var action: NNCanvasAction
    init(_ action: NNCanvasAction) { self.action = action }
}

enum NNInkRenderer {
    /// A viewport-sized drawing used by export and recognition. Invalid blobs are
    /// skipped for display; the source records remain intact in the notebook.
    static func projectedDrawing(records: [NNInkRecord], viewport: NNViewport, size: CGSize) -> PKDrawing {
        let area = viewport.worldRect(for: size, padding: 16)
        var strokes: [PKStroke] = []
        for record in records where record.isGeometricallyValid && record.worldBounds.intersects(area) {
            guard let local = try? PKDrawing(data: record.data),
                  let projected = record.projected(local, viewport: viewport, size: size) else { continue }
            strokes.append(contentsOf: projected.strokes)
        }
        return PKDrawing(strokes: strokes)
    }

    /// Public PencilKit renders ink as an image. PDF backgrounds can remain vector;
    /// this ink overlay is rasterized, capped to protect export memory usage.
    @MainActor
    static func render(state: NNInkState, in context: CGContext, viewport: NNViewport,
                       size: CGSize, rasterScale: CGFloat = 2, paperBounds: NNPaperBounds? = nil) {
        let safeScale = NNCanvasMemoryPolicy.rasterScale(size: size, requested: rasterScale,
                                                        maximumPixels: 8_388_608)
        guard safeScale > 0 else { return }
        context.saveGState(); UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext(); context.restoreGState() }
        context.clip(to: CGRect(origin: .zero, size: size))
        if let paperBounds {
            let rects = paperBounds.screenRects(origin: CGPoint(x: viewport.x, y: viewport.y),
                                               scale: viewport.scale, canvasSize: size)
            context.addPath(NNPaperBounds.path(rects: rects).cgPath)
            context.clip()
        }
        let area = viewport.worldRect(for: size, padding: 2)
        // Decode and crop one local stroke at a time. Projecting all paths to a
        // multi-million-point drawing first can exhaust PencilKit's tile cache
        // even when the final requested image is only screen-sized.
        for record in state.records where record.isGeometricallyValid && record.worldBounds.intersects(area) {
            autoreleasepool {
                guard let local = try? PKDrawing(data: record.data) else { return }
                renderLocal(record, drawing: local, in: context, viewport: viewport,
                            size: size, rasterScale: safeScale)
            }
        }
    }

    @MainActor
    static func preview(state: NNInkState, viewport: NNViewport, size: CGSize) -> UIImage? {
        let scale = NNCanvasMemoryPolicy.rasterScale(size: size, requested: 1)
        guard scale > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = scale; format.opaque = false
        return autoreleasepool {
            UIGraphicsImageRenderer(size: size, format: format).image { output in
                render(state: state, in: output.cgContext, viewport: viewport, size: size, rasterScale: scale)
            }
        }
    }

    @MainActor
    private static func renderLocal(_ record: NNInkRecord, drawing: PKDrawing, in context: CGContext,
                                    viewport: NNViewport, size: CGSize, rasterScale: CGFloat) {
        let camera = viewport.forGeometry
        let factor = record.worldPerPoint * camera.scale
        let origin = camera.screenPoint(from: CGPoint(x: record.originX, y: record.originY), in: size)
        guard factor.isFinite, factor > 0, origin.x.isFinite, origin.y.isFinite else { return }
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1)
        var crop = CGRect(x: (screen.minX - origin.x) / factor, y: (screen.minY - origin.y) / factor,
                          width: screen.width / factor, height: screen.height / factor).intersection(drawing.bounds)
        guard !crop.isNull, !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { return }
        // An extreme zoom can magnify an old stroke millions of times. Keep
        // UIImage's local scale ordinary; the final clipped image is enlarged
        // by the destination transform, without allocating its world extent.
        let localScale = min(64, max(0.000001, factor * rasterScale))
        let minimumSide = 1 / localScale
        if crop.width < minimumSide { crop = crop.insetBy(dx: -(minimumSide - crop.width) / 2, dy: 0) }
        if crop.height < minimumSide { crop = crop.insetBy(dx: 0, dy: -(minimumSide - crop.height) / 2) }
        let safeLocalScale = NNCanvasMemoryPolicy.rasterScale(size: crop.size, requested: localScale,
                                                             maximumPixels: 8_388_608)
        guard safeLocalScale > 0 else { return }
        let image = drawing.image(from: crop, scale: safeLocalScale)
        let destination = CGRect(x: origin.x + crop.minX * factor, y: origin.y + crop.minY * factor,
                                 width: crop.width * factor, height: crop.height * factor)
        guard destination.minX.isFinite, destination.minY.isFinite,
              destination.width.isFinite, destination.height.isFinite else { return }
        image.draw(in: destination)
    }
}

// A size-bucketed spatial grid avoids walking every stored stroke at ordinary
// zoom levels. Very large viewports fall back to scanning one bucket's members.
// An entry crosses at most four cells because each cell is >= its bounds size.
private struct NNInkSpatialIndex {
    private struct Key: Hashable { var x: Int64; var y: Int64 }
    private final class Level {
        var cellSize: Double
        var cells: [Key: Set<UUID>] = [:]
        var members: Set<UUID> = []
        init(cellSize: Double) { self.cellSize = cellSize }
    }
    private var levels: [Int: Level] = [:]

    mutating func rebuild(_ records: [NNInkRecord]) {
        levels.removeAll(keepingCapacity: true)
        for record in records where record.isGeometricallyValid {
            let bounds = record.worldBounds
            let dimension = max(Double(bounds.width), Double(bounds.height), 1.0 / 4096.0)
            let exponent = max(-12, min(48, Int(ceil(log2(dimension)))))
            let cell = pow(2.0, Double(exponent))
            let minX = Int64(floor(Double(bounds.minX) / cell))
            let maxX = Int64(floor(Double(bounds.maxX) / cell))
            let minY = Int64(floor(Double(bounds.minY) / cell))
            let maxY = Int64(floor(Double(bounds.maxY) / cell))
            // A value-type level copied its full cells dictionary and members
            // set on every insertion (quadratic rebuild allocations). Mutate
            // one owned level in place instead.
            let level = levels[exponent] ?? Level(cellSize: cell)
            level.members.insert(record.id)
            // Invalid external data must not create an unbounded loop.
            if maxX - minX <= 2 && maxY - minY <= 2 {
                for x in minX...maxX {
                    for y in minY...maxY { level.cells[Key(x: x, y: y), default: []].insert(record.id) }
                }
            }
            levels[exponent] = level
        }
    }

    func candidates(in rect: CGRect) -> Set<UUID> {
        guard !rect.isNull, !rect.isInfinite, rect.minX.isFinite, rect.maxX.isFinite,
              rect.minY.isFinite, rect.maxY.isFinite, rect.width >= 0, rect.height >= 0 else { return [] }
        var ids: Set<UUID> = []
        for level in levels.values {
            let minX = Int64(floor(Double(rect.minX) / level.cellSize))
            let maxX = Int64(floor(Double(rect.maxX) / level.cellSize))
            let minY = Int64(floor(Double(rect.minY) / level.cellSize))
            let maxY = Int64(floor(Double(rect.maxY) / level.cellSize))
            // At an overview zoom, scanning this level is cheaper than traversing
            // millions of empty cells. Final intersection checks still apply.
            if maxX - minX > 24 || maxY - minY > 24 {
                ids.formUnion(level.members)
            } else {
                for x in minX...maxX {
                    for y in minY...maxY {
                        if let members = level.cells[Key(x: x, y: y)] { ids.formUnion(members) }
                    }
                }
            }
        }
        return ids
    }
}

@MainActor
final class NNCanvasController {
    fileprivate weak var host: NNCanvasHostView?
    /// Flush synchronously before switching sections/notebooks, exporting, or
    /// saving on scene inactivity. This closes the estimated-force debounce gap.
    func flush() { host?.flushPendingInk() }
}

/// Public-property bucket only; an exact PKDrawing equality check always follows.
/// Opaque dataRepresentation() bytes are not a semantic fingerprint and are used
/// solely for persistence. Two identical archives need not have identical bytes.
private struct NNStrokeMatchKey: Hashable {
    let seed: UInt32
    let pointCount: Int
    let x: UInt64
    let y: UInt64
    let width: UInt64
    let height: UInt64
    init(_ stroke: PKStroke) {
        seed = stroke.randomSeed
        pointCount = stroke.path.count
        let bounds = stroke.renderBounds
        x = Double(bounds.minX).bitPattern
        y = Double(bounds.minY).bitPattern
        width = Double(bounds.width).bitPattern
        height = Double(bounds.height).bitPattern
    }
}

private struct NNProjectedStrokeEntry {
    let id: UUID
    let drawing: PKDrawing
}

private struct NNPendingInkCleanup {
    let baseline: PKDrawing
    let mode: NNInkCleanupMode
}

@MainActor
struct NNCanvasView: UIViewRepresentable {
    @Binding var state: NNInkState
    var style: NNCanvasStyle
    var command: NNCanvasCommand?
    var drawBackground: (CGContext, NNViewport, CGSize) -> Void
    var onWorldTap: (CGPoint) -> Void
    var onPointerWorldTap: (CGPoint) -> Void = { _ in }
    var onDrawingSettled: ([PKStroke], NNViewport, CGSize) -> Void
    var onHistoryChanged: (Bool, Bool) -> Void
    var onPencilDoubleTap: () -> Void = {}
    var onPencilSqueeze: () -> Void = {}
    var onUndoRequested: (() -> Void)? = nil
    var onRedoRequested: (() -> Void)? = nil
    var drawForeground: (CGContext, NNViewport, CGSize) -> Void = { _, _, _ in }
    var controller: NNCanvasController? = nil
    var onRenderingModeChanged: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> NNCanvasHostView {
        let view = NNCanvasHostView()
        configure(view)
        return view
    }

    func updateUIView(_ view: NNCanvasHostView, context: Context) { configure(view) }

    private func configure(_ view: NNCanvasHostView) {
        controller?.host = view
        view.onStateChange = { state = $0 }
        view.onWorldTap = onWorldTap
        view.onPointerWorldTap = onPointerWorldTap
        view.onDrawingSettled = onDrawingSettled
        view.onHistoryChanged = onHistoryChanged
        view.onPencilDoubleTap = onPencilDoubleTap
        view.onPencilSqueeze = onPencilSqueeze
        view.onUndoRequested = onUndoRequested
        view.onRedoRequested = onRedoRequested
        view.onRenderingModeChanged = onRenderingModeChanged
        view.drawBackground = drawBackground
        view.drawForeground = drawForeground
        view.configure(state: state, style: style, command: command)
    }

    static func dismantleUIView(_ view: NNCanvasHostView, coordinator: ()) {
        view.finishAndDisconnect()
    }
}

@MainActor
final class NNCanvasHostView: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    var onStateChange: (NNInkState) -> Void = { _ in }
    var onWorldTap: (CGPoint) -> Void = { _ in }
    var onPointerWorldTap: (CGPoint) -> Void = { _ in }
    var onDrawingSettled: ([PKStroke], NNViewport, CGSize) -> Void = { _, _, _ in }
    var onHistoryChanged: (Bool, Bool) -> Void = { _, _ in }
    var onPencilDoubleTap: () -> Void = {}
    var onPencilSqueeze: () -> Void = {}
    var onUndoRequested: (() -> Void)?
    var onRedoRequested: (() -> Void)?
    var onRenderingModeChanged: (Bool) -> Void = { _ in }
    var drawBackground: (CGContext, NNViewport, CGSize) -> Void = { _, _, _ in }
    var drawForeground: (CGContext, NNViewport, CGSize) -> Void = { _, _, _ in }

    private let paper = NNCanvasBackdropView()
    private let foreground = NNCanvasBackdropView()
    private let inkPreview = UIImageView()
    private let canvas = NNPencilCanvasView()
    private let shapeLayer = CAShapeLayer()
    private var snapshot = NNInkState()
    private var boundSnapshot: NNInkState?
    private var style = NNCanvasStyle()
    private var hasState = false
    private var hasStyle = false
    private var projectionSize: CGSize = .zero
    private var projectionViewport = NNViewport()
    private var index = NNInkSpatialIndex()
    private var decoded = NNBoundedDisplayCache<UUID, PKDrawing>(
        costLimit: NNCanvasMemoryPolicy.decodedByteLimit, countLimit: NNCanvasMemoryPolicy.decodedEntryLimit)
    private var usesInkPreview = false
    private var memoryPressure = false
    private var visibleIDs: Set<UUID> = []
    private var projectionMatches: [NNStrokeMatchKey: [NNProjectedStrokeEntry]] = [:]
    private var projectionOrder: [UUID] = []
    private var projectionDrawing = PKDrawing()
    private var suppressDrawingCallbacks = false
    private var projectionGeneration = 0
    private var initialRecognitionDone = false
    private var dirty = false
    private var isUsingTool = false
    private var pendingBeforeEdit: [NNInkRecord]?
    private var pendingInkCleanup: NNPendingInkCleanup?
    private var commitWork: DispatchWorkItem?
    private var undoStack: [[NNInkRecord]] = []
    private var redoStack: [[NNInkRecord]] = []
    private let historyLimit = 60
    private var lastCommandID: UUID?
    private var panActive = false
    private var pinchActive = false
    private var lastPinchCenter: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1
    private var lastProjectionTime: CFTimeInterval = 0
    private var shapeStart: CGPoint?

    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(didPinch(_:)))
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(didTap(_:)))
    private lazy var shapePan = UIPanGestureRecognizer(target: self, action: #selector(didDrawShape(_:)))
    private lazy var pointerPan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
    private lazy var scrollPan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
    private lazy var pointerTap = UITapGestureRecognizer(target: self, action: #selector(didPointerTap(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .systemBackground
        paper.isOpaque = true
        paper.isUserInteractionEnabled = false
        addSubview(paper)
        inkPreview.isUserInteractionEnabled = false
        inkPreview.contentMode = .scaleToFill
        inkPreview.clipsToBounds = true
        addSubview(inkPreview)
        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.contentInset = .zero
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.clipsToBounds = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.onUndo = { [weak self] in
            guard let self else { return }
            self.flushEdits()
            if let callback = self.onUndoRequested { callback() } else { self.perform(.undo) }
        }
        canvas.onRedo = { [weak self] in
            guard let self else { return }
            self.flushEdits()
            if let callback = self.onRedoRequested { callback() } else { self.perform(.redo) }
        }
        addSubview(canvas)
        foreground.isOpaque = false
        foreground.clearsToPaper = false
        foreground.backgroundColor = .clear
        foreground.isUserInteractionEnabled = false
        addSubview(foreground)
        shapeLayer.fillColor = UIColor.clear.cgColor
        shapeLayer.lineCap = .round
        shapeLayer.lineJoin = .round
        layer.addSublayer(shapeLayer)
        for gesture in [pan, pinch, tap, shapePan, pointerPan, scrollPan, pointerTap] {
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            addGestureRecognizer(gesture)
        }
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.allowedScrollTypesMask = []
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                   NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerPan.allowedScrollTypesMask = []
        scrollPan.allowedTouchTypes = []
        scrollPan.allowedScrollTypesMask = .all
        pointerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerTap.require(toFail: pointerPan)
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                 NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        tap.require(toFail: pan)
        tap.require(toFail: shapePan)
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)
        paper.render = { [weak self] context, size in
            guard let self else { return }
            self.drawBackground(context, self.snapshot.viewport, size)
        }
        foreground.render = { [weak self] context, size in
            guard let self else { return }
            self.drawForeground(context, self.snapshot.viewport, size)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(receivedMemoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        paper.frame = bounds
        foreground.frame = bounds
        if projectionSize != bounds.size {
            // Capture the old viewport before a rotation or Split View resize.
            // Its ink is expressed in the OLD point size until this commit.
            flushEdits()
            canvas.transform = .identity
            canvas.frame = bounds
            inkPreview.transform = .identity
            inkPreview.frame = bounds
            canvas.contentSize = bounds.size
            shapeLayer.frame = bounds
            rebuildProjection()
        }
        paper.setNeedsDisplay()
        foreground.setNeedsDisplay()
    }

    func configure(state: NNInkState, style newStyle: NNCanvasStyle, command: NNCanvasCommand?) {
        // Full value comparison intentionally permits undo to restore an older
        // revision. A monotonically increasing revision test would break undo.
        // Ignore the echoed last binding while a pan/ink transaction is live.
        // Background UI updates must not rewind an uncommitted camera gesture.
        if !hasState || state != boundSnapshot {
            commitWork?.cancel()
            commitWork = nil
            dirty = false
            pendingBeforeEdit = nil
            pendingInkCleanup = nil
            isUsingTool = false
            let changedDocument = !hasState || state.id != snapshot.id
            snapshot = state
            boundSnapshot = state
            snapshot.viewport = state.viewport.sanitized
            hasState = true
            index.rebuild(snapshot.records)
            // An external replacement may reuse an ID with changed stroke bytes.
            decoded.removeAll()
            if changedDocument { undoStack.removeAll(); redoStack.removeAll() }
            rebuildProjection()
        }
        if !hasStyle || !style.isEquivalent(to: newStyle) {
            if self.style.tool != newStyle.tool || self.style.cleanupMode != newStyle.cleanupMode {
                // Avoid mutating the SwiftUI binding during updateUIView.
                DispatchQueue.main.async { [weak self] in self?.flushEdits() }
            }
            style = newStyle
            hasStyle = true
            applyStyle()
        } else if !canvas.drawingGestureRecognizer.isEnabled && !panActive && !pinchActive {
            applyStyle()
        }
        paper.setNeedsDisplay()
        foreground.setNeedsDisplay()
        if let command, command.id != lastCommandID {
            lastCommandID = command.id
            let documentID = snapshot.id
            // SwiftUI must not be mutated from inside updateUIView.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.snapshot.id == documentID else { return }
                self.perform(command.action)
            }
        }
    }

    func finishAndDisconnect() {
        flushPendingInk()
        commitWork?.cancel()
        canvas.delegate = nil
        onStateChange = { _ in }
        onDrawingSettled = { _, _, _ in }
        onPencilSqueeze = {}
        onHistoryChanged = { _, _ in }
        onRenderingModeChanged = { _ in }
        NotificationCenter.default.removeObserver(self)
        decoded.removeAll(); inkPreview.image = nil
        projectionMatches = [:]; projectionDrawing = PKDrawing()
        canvas.drawing = PKDrawing()
    }

    func flushPendingInk() {
        if panActive || pinchActive {
            panActive = false
            pinchActive = false
            rebuildProjection()
            applyStyle()
            publish()
        }
        if !suppressDrawingCallbacks && !panActive && !pinchActive &&
            canvas.drawing != projectionDrawing {
            dirty = true
        }
        flushEdits()
    }

    private func applyStyle() {
        updatePaperMask()
        let previewEditingTool = usesInkPreview && [.eraser, .bitmapEraser, .lasso].contains(style.tool)
        canvas.isUserInteractionEnabled = !style.readOnly && !previewEditingTool && style.tool != .navigate && !style.tool.isShape
        canvas.tool = style.pencilKitTool()
        canvas.isRulerActive = style.ruler && !style.readOnly && !style.tool.isShape
        canvas.drawingPolicy = style.fingerDrawing ? .anyInput : .pencilOnly
        canvas.drawingGestureRecognizer.allowedTouchTypes = style.fingerDrawing
            ? [NSNumber(value: UITouch.TouchType.pencil.rawValue), NSNumber(value: UITouch.TouchType.direct.rawValue)]
            : [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pointerPan.isEnabled = style.readOnly || style.tool == .navigate
        canvas.drawingGestureRecognizer.isEnabled = !style.readOnly && style.tool != .navigate &&
            !previewEditingTool && !style.tool.isShape && !panActive && !pinchActive
        let directDrawing = style.fingerDrawing && !style.readOnly && style.tool != .navigate
        pan.minimumNumberOfTouches = directDrawing ? 2 : 1
        pan.maximumNumberOfTouches = 2
        shapePan.isEnabled = style.tool.isShape && !style.readOnly
        shapePan.minimumNumberOfTouches = 1
        shapePan.maximumNumberOfTouches = 1
        shapePan.allowedTouchTypes = style.fingerDrawing
            ? [NSNumber(value: UITouch.TouchType.pencil.rawValue), NSNumber(value: UITouch.TouchType.direct.rawValue)]
            : [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        tap.isEnabled = style.readOnly || style.tool == .navigate || !style.fingerDrawing
        // A Pencil dot is ink (including decimal points), not a card tap.
        tap.allowedTouchTypes = style.readOnly || style.tool == .navigate
            ? [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    private func projectedPaperRects(viewport: NNViewport, size: CGSize) -> [CGRect]? {
        style.paperBounds?.screenRects(origin: CGPoint(x: viewport.x, y: viewport.y),
                                       scale: viewport.scale, canvasSize: size)
    }

    private func updatePaperMask() {
        guard let rects = projectedPaperRects(viewport: projectionViewport, size: projectionSize) else {
            canvas.layer.mask = nil; inkPreview.layer.mask = nil; shapeLayer.mask = nil
            canvas.inkHitPath = nil
            return
        }
        let path = NNPaperBounds.path(rects: rects)
        canvas.inkHitPath = path
        for target in [canvas.layer, inkPreview.layer, shapeLayer] {
            let mask = CAShapeLayer()
            mask.frame = CGRect(origin: .zero, size: projectionSize)
            mask.path = path.cgPath
            mask.fillColor = UIColor.black.cgColor
            target.mask = mask
        }
    }

    private func constrainedDrawing(_ drawing: PKDrawing, viewport: NNViewport,
                                    size: CGSize, preserveExisting: Bool) -> PKDrawing {
        guard let rects = projectedPaperRects(viewport: viewport, size: size) else { return drawing }
        var remainingMatches = projectionMatches
        return PKDrawing(strokes: drawing.strokes.flatMap { stroke -> [PKStroke] in
            if preserveExisting {
                let key = NNStrokeMatchKey(stroke)
                let single = PKDrawing(strokes: [stroke])
                if var entries = remainingMatches[key],
                   let match = entries.firstIndex(where: { $0.drawing == single }) {
                    entries.remove(at: match)
                    remainingMatches[key] = entries
                    // Legacy ink remains byte-for-byte available in storage.
                    // The display mask still keeps it outside paged paper.
                    return [stroke]
                }
            }
            return NNPaperBounds.clipped(stroke, to: rects)
        })
    }

    private func rebuildProjection() {
        guard hasState, bounds.width > 0, bounds.height > 0,
              bounds.width.isFinite, bounds.height.isFinite else { return }
        // Pending cleanup belongs to the old viewport's newly captured ink.
        pendingInkCleanup = nil
        projectionGeneration &+= 1
        let generation = projectionGeneration
        suppressDrawingCallbacks = true
        canvas.transform = .identity
        inkPreview.transform = .identity
        inkPreview.frame = bounds
        canvas.frame = bounds
        canvas.contentSize = bounds.size
        canvas.contentOffset = .zero
        projectionSize = bounds.size
        projectionViewport = snapshot.viewport
        let area = snapshot.viewport.worldRect(for: bounds.size, padding: 180)
        let candidates = index.candidates(in: area)
        let records = snapshot.records.filter { candidates.contains($0.id) && $0.worldBounds.intersects(area) }
        var archivedBytes = 0
        var extent = 0.0
        for record in records {
            archivedBytes += min(record.data.count, NNCanvasMemoryPolicy.nativeArchiveLimit + 1)
            extent = max(extent, record.width * record.worldPerPoint * snapshot.viewport.scale,
                         record.height * record.worldPerPoint * snapshot.viewport.scale)
        }
        let needsPreview = NNCanvasMemoryPolicy.requiresPreview(recordCount: records.count,
                                                                archiveBytes: archivedBytes,
                                                                projectedExtent: extent)
            || (memoryPressure && records.count > 1_000)
        decoded.retainOnly(Set(records.map(\.id)))
        visibleIDs.removeAll(keepingCapacity: true)
        projectionMatches.removeAll(keepingCapacity: true)
        projectionOrder.removeAll(keepingCapacity: true)
        if needsPreview {
            decoded.removeAll()
            projectionDrawing = PKDrawing()
            canvas.drawing = projectionDrawing
            // The preview contains ALL stored visible ink. It is never used as
            // replacement source data when new native strokes are committed.
            inkPreview.image = NNInkRenderer.preview(state: snapshot, viewport: snapshot.viewport, size: bounds.size)
            setPreviewMode(true)
            finishProjection(generation: generation)
            return
        }
        inkPreview.image = nil
        setPreviewMode(false)
        var strokes: [PKStroke] = []
        var pointCount = 0
        for record in records {
            let local: PKDrawing
            if let cached = decoded.value(for: record.id) { local = cached }
            else if let loaded = try? PKDrawing(data: record.data) {
                local = loaded
                let points = loaded.strokes.reduce(0) { $0 + $1.path.count }
                decoded.insert(loaded, for: record.id, cost: max(record.data.count * 4, points * 112))
            } else {
                // Keep corrupt/unreadable records in storage; never silently
                // replace an unreadable drawing with an empty one.
                continue
            }
            pointCount += local.strokes.reduce(0) { $0 + $1.path.count }
            if pointCount > NNCanvasMemoryPolicy.nativePointLimit {
                strokes.removeAll(keepingCapacity: false)
                visibleIDs = []; projectionMatches = [:]; projectionOrder = []
                decoded.removeAll(); projectionDrawing = PKDrawing(); canvas.drawing = projectionDrawing
                inkPreview.image = NNInkRenderer.preview(state: snapshot, viewport: snapshot.viewport, size: bounds.size)
                setPreviewMode(true)
                finishProjection(generation: generation)
                return
            }
            guard let projected = record.projected(local, viewport: snapshot.viewport, size: bounds.size) else { continue }
            visibleIDs.insert(record.id)
            projectionOrder.append(record.id)
            for stroke in projected.strokes {
                strokes.append(stroke)
                let key = NNStrokeMatchKey(stroke)
                projectionMatches[key, default: []].append(
                    NNProjectedStrokeEntry(id: record.id, drawing: PKDrawing(strokes: [stroke]))
                )
            }
        }
        let projectedDrawing = PKDrawing(strokes: strokes)
        projectionDrawing = projectedDrawing
        canvas.drawing = projectedDrawing
        finishProjection(generation: generation)
    }

    private func finishProjection(generation: Int) {
        updatePaperMask()
        canvas.undoManager?.removeAllActions()
        dirty = false
        lastProjectionTime = CACurrentMediaTime()
        paper.setNeedsDisplay()
        foreground.setNeedsDisplay()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.projectionGeneration == generation else { return }
            self.suppressDrawingCallbacks = false
            if !self.initialRecognitionDone, !self.style.readOnly, !self.isUsingTool,
               !self.canvas.drawing.strokes.isEmpty {
                self.initialRecognitionDone = true
                self.onDrawingSettled(self.recognitionStrokes(around: self.canvas.drawing.strokes),
                                      self.projectionViewport, self.projectionSize)
            }
        }
    }

    private func setPreviewMode(_ value: Bool) {
        guard usesInkPreview != value else { return }
        usesInkPreview = value
        applyStyle()
        DispatchQueue.main.async { [weak self] in self?.onRenderingModeChanged(value) }
    }

    @objc private func receivedMemoryWarning() {
        decoded.removeAll()
        undoStack = []; redoStack = []
        memoryPressure = true
        // A live stroke must be committed before changing its display source.
        flushEdits()
        rebuildProjection()
    }

    // MARK: PencilKit editing

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        guard !suppressDrawingCallbacks, !style.readOnly else { return }
        commitWork?.cancel()
        if pendingBeforeEdit == nil { pendingBeforeEdit = snapshot.records }
        if style.tool.isInk && !style.ruler && style.cleanupMode != .off &&
            NNPencilInkCleanup.isSupportedRuntime {
            if let pendingInkCleanup, pendingInkCleanup.mode != style.cleanupMode {
                // A mode change during an uncommitted batch must not reinterpret
                // earlier ink. Keep the batch's geometry as drawn.
                self.pendingInkCleanup = nil
            } else if pendingInkCleanup == nil {
                pendingInkCleanup = NNPendingInkCleanup(baseline: canvasView.drawing, mode: style.cleanupMode)
            }
        } else {
            // Erasers and native lasso edits must never enter the cleanup path.
            pendingInkCleanup = nil
        }
        isUsingTool = true
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !suppressDrawingCallbacks, !style.readOnly, !panActive, !pinchActive else { return }
        // Some PencilKit versions report a programmatic assignment on a later
        // run-loop turn. Recognizing the assigned value avoids phantom edits.
        guard canvasView.drawing != projectionDrawing else { return }
        if pendingBeforeEdit == nil { pendingBeforeEdit = snapshot.records }
        dirty = true
        if !isUsingTool { scheduleCommit() }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard !suppressDrawingCallbacks else { return }
        isUsingTool = false
        // PencilKit may deliver final estimated-force updates after this event.
        scheduleCommit()
    }

    private func scheduleCommit() {
        commitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushEdits() }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
    }

    private func flushEdits() {
        commitWork?.cancel()
        commitWork = nil
        guard dirty, projectionSize.width > 0, projectionSize.height > 0 else {
            if !isUsingTool { pendingBeforeEdit = nil; pendingInkCleanup = nil }
            return
        }
        let committedDrawing = constrainedDrawing(drawingForCommit(), viewport: projectionViewport,
                                                  size: projectionSize, preserveExisting: true)
        let before = pendingBeforeEdit ?? snapshot.records
        let sourceByID = Dictionary(snapshot.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var matches = projectionMatches
        var nextMatches: [NNStrokeMatchKey: [NNProjectedStrokeEntry]] = [:]
        var replacements: [NNInkRecord] = []
        var matched: Set<UUID> = []
        for stroke in committedDrawing.strokes {
            let key = NNStrokeMatchKey(stroke)
            let singleDrawing = PKDrawing(strokes: [stroke])
            if var entries = matches[key], let matchIndex = entries.firstIndex(where: { $0.drawing == singleDrawing }) {
                let id = entries.remove(at: matchIndex).id
                matches[key] = entries
                if let existing = sourceByID[id], !matched.contains(id) {
                    replacements.append(existing)
                    matched.insert(id)
                    nextMatches[key, default: []].append(NNProjectedStrokeEntry(id: id, drawing: singleDrawing))
                    continue
                }
            }
            if let captured = NNInkRecord.capture(stroke, viewport: projectionViewport, size: projectionSize) {
                replacements.append(captured)
                nextMatches[key, default: []].append(NNProjectedStrokeEntry(id: captured.id, drawing: singleDrawing))
            }
        }

        // Preserve offscreen data verbatim. Insert new fragments in the visible
        // sequence while retaining unchanged strokes as ordering anchors. This
        // also preserves normal marker/pen stacking across navigation.
        let unchangedIDs = Set(replacements.map(\.id)).intersection(visibleIDs)
        var output: [NNInkRecord] = []
        var pending: [NNInkRecord] = []
        var beforeAnchor: [UUID: [NNInkRecord]] = [:]
        for replacement in replacements {
            if unchangedIDs.contains(replacement.id) {
                beforeAnchor[replacement.id] = pending
                pending.removeAll(keepingCapacity: true)
            } else { pending.append(replacement) }
        }
        let trailing = pending
        let lastVisibleIndex = snapshot.records.lastIndex { visibleIDs.contains($0.id) }
        for (position, record) in snapshot.records.enumerated() {
            if !visibleIDs.contains(record.id) { output.append(record) }
            else if unchangedIDs.contains(record.id) {
                output.append(contentsOf: beforeAnchor[record.id] ?? [])
                output.append(record)
            }
            if position == lastVisibleIndex { output.append(contentsOf: trailing) }
        }
        if lastVisibleIndex == nil { output.append(contentsOf: replacements) }
        // If every original visible stroke was changed, trailing contains the
        // entire replacement drawing and is inserted at the old visible tail.
        snapshot.records = output
        snapshot.revision &+= 1
        dirty = false
        pendingBeforeEdit = nil
        if before != snapshot.records { recordUndo(before) }
        index.rebuild(snapshot.records)
        let liveIDs = Set(snapshot.records.map(\.id))
        decoded.retainOnly(liveIDs.intersection(visibleIDs))
        let settled = committedDrawing.strokes
        let camera = projectionViewport
        let size = projectionSize
        // Keep native selection for all normal edits. Only an eligible new-ink
        // cleanup replaces the drawing, once, after the estimated-force debounce.
        // Cleanup and stroke capture share the SAME notebook undo transaction.
        visibleIDs = Set(replacements.map(\.id))
        projectionOrder = replacements.map(\.id)
        projectionMatches = nextMatches
        projectionDrawing = committedDrawing
        if canvas.drawing != committedDrawing {
            let wasSuppressed = suppressDrawingCallbacks
            suppressDrawingCallbacks = true
            canvas.drawing = committedDrawing
            suppressDrawingCallbacks = wasSuppressed
        }
        canvas.undoManager?.removeAllActions()
        publish()
        onDrawingSettled(recognitionStrokes(around: settled), camera, size)
        if (usesInkPreview && committedDrawing.strokes.count >= 128)
            || committedDrawing.strokes.count > NNCanvasMemoryPolicy.nativeRecordLimit
            || committedDrawing.strokes.reduce(0, { $0 + $1.path.count }) > NNCanvasMemoryPolicy.nativePointLimit {
            // Fold a long run of newly added ink into the bounded preview.
            // Source records are already durable; this is a display update.
            rebuildProjection()
        }
    }

    private func recognitionStrokes(around current: [PKStroke]) -> [PKStroke] {
        guard usesInkPreview, let last = current.last else { return current }
        let bounds = last.renderBounds
        let halfHeight = max(80, bounds.width * 3, bounds.height * 2)
        let screenArea = CGRect(x: bounds.minX - 1_200, y: bounds.midY - halfHeight,
                                width: 1_400, height: halfHeight * 2)
        let origin = projectionViewport.worldPoint(from: screenArea.origin, in: projectionSize)
        let worldArea = CGRect(x: origin.x, y: origin.y, width: screenArea.width / projectionViewport.scale,
                               height: screenArea.height / projectionViewport.scale)
        let candidates = index.candidates(in: worldArea)
        var nearby: [PKStroke] = []
        var pointCount = 0
        var archiveBytes = 0
        for record in snapshot.records where !visibleIDs.contains(record.id) && candidates.contains(record.id)
            && record.worldBounds.intersects(worldArea) {
            let extent = max(record.width, record.height) * record.worldPerPoint * projectionViewport.scale
            guard extent.isFinite, extent <= NNCanvasMemoryPolicy.nativeExtentLimit else { continue }
            guard nearby.count < 1_000, archiveBytes + record.data.count <= 2 * 1024 * 1024 else { break }
            let loaded: [PKStroke]? = autoreleasepool {
                guard let local = try? PKDrawing(data: record.data) else { return nil }
                let count = local.strokes.reduce(0) { $0 + $1.path.count }
                guard pointCount + count <= 65_536 else { return nil }
                pointCount += count
                return record.projected(local, viewport: projectionViewport, size: projectionSize)?.strokes
            }
            if let loaded { nearby.append(contentsOf: loaded); archiveBytes += record.data.count }
        }
        // Existing ink in a safe preview still supplies nearby operands when
        // the user writes '='. Huge/offscreen paths never enter OCR's drawing.
        return nearby + current
    }

    private func drawingForCommit() -> PKDrawing {
        let current = canvas.drawing
        defer { pendingInkCleanup = nil }
        guard !isUsingTool, let pending = pendingInkCleanup else { return current }
        let baselineCount = pending.baseline.strokes.count
        let strokes = current.strokes
        guard strokes.count > baselineCount, strokes.count - baselineCount <= 128,
              PKDrawing(strokes: Array(strokes.prefix(baselineCount))) == pending.baseline else {
            // A changed old stroke means erase/move/replace, not append-only ink.
            return current
        }
        let additions = strokes[baselineCount...]
        guard additions.reduce(0, { $0 + $1.path.count }) <= 65_536 else { return current }
        var cleaned = strokes
        var changed = false
        for index in baselineCount..<strokes.count {
            if let replacement = NNPencilInkCleanup.cleaned(strokes[index], mode: pending.mode) {
                cleaned[index] = replacement
                changed = true
            }
        }
        guard changed else { return current }
        var result = current
        result.strokes = cleaned
        return result
    }

    private func publish() {
        boundSnapshot = snapshot
        onStateChange(snapshot)
        onHistoryChanged(!undoStack.isEmpty, !redoStack.isEmpty)
    }

    private func recordUndo(_ before: [NNInkRecord]) {
        // The enclosing notebook can supply unified text/media/ink history.
        // Do not keep a second large snapshot history when it owns Undo.
        guard onUndoRequested == nil else {
            undoStack.removeAll(); redoStack.removeAll(); return
        }
        undoStack.append(before)
        if undoStack.count > historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    // MARK: Navigation

    private func beginNavigation() {
        if !panActive && !pinchActive {
            flushEdits()
            isUsingTool = false
            canvas.drawingGestureRecognizer.isEnabled = false
        }
    }

    private func updateNavigationPreview() {
        snapshot.viewport = snapshot.viewport.sanitized
        let ratio = CGFloat(snapshot.viewport.scale / projectionViewport.scale)
        let dx = CGFloat((projectionViewport.x - snapshot.viewport.x) * snapshot.viewport.scale)
        let dy = CGFloat((projectionViewport.y - snapshot.viewport.y) * snapshot.viewport.scale)
        // Cheap affine feedback follows the fingers every frame. Periodic
        // reprojection fills newly exposed paper without a gigantic backing view.
        canvas.transform = CGAffineTransform(a: ratio, b: 0, c: 0, d: ratio, tx: dx, ty: dy)
        inkPreview.transform = canvas.transform
        paper.setNeedsDisplay()
        foreground.setNeedsDisplay()
        // Repeated async PencilKit renders at 60 Hz can outlive the gesture and
        // retain many intermediate drawings. Preview mode waits for finger-up;
        // native mode fills exposed areas at a bounded 6 Hz.
        if !usesInkPreview && CACurrentMediaTime() - lastProjectionTime > 0.16 { rebuildProjection() }
    }

    private func endNavigationIfNeeded() {
        guard !panActive, !pinchActive else { return }
        rebuildProjection()
        applyStyle()
        publish()
    }

    @objc private func didPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            beginNavigation()
            panActive = true
            gesture.setTranslation(.zero, in: self)
        case .changed:
            let delta = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            guard !pinchActive else { return }
            snapshot.viewport.x -= Double(delta.x) / snapshot.viewport.scale
            snapshot.viewport.y -= Double(delta.y) / snapshot.viewport.scale
            updateNavigationPreview()
        case .ended, .cancelled, .failed:
            panActive = false
            endNavigationIfNeeded()
        default: break
        }
    }

    @objc private func didPinch(_ gesture: UIPinchGestureRecognizer) {
        let center = gesture.location(in: self)
        switch gesture.state {
        case .began:
            beginNavigation()
            pinchActive = true
            lastPinchCenter = center
            lastPinchScale = gesture.scale
        case .changed:
            let worldAnchor = snapshot.viewport.worldPoint(from: lastPinchCenter, in: bounds.size)
            let multiplier = Double(gesture.scale / max(0.0001, lastPinchScale))
            snapshot.viewport.scale = min(NNViewport.maximumScale,
                                          max(NNViewport.minimumScale, snapshot.viewport.scale * multiplier))
            snapshot.viewport.x = Double(worldAnchor.x) - Double(center.x - bounds.width / 2) / snapshot.viewport.scale
            snapshot.viewport.y = Double(worldAnchor.y) - Double(center.y - bounds.height / 2) / snapshot.viewport.scale
            lastPinchCenter = center
            lastPinchScale = gesture.scale
            updateNavigationPreview()
        case .ended, .cancelled, .failed:
            pinchActive = false
            pan.setTranslation(.zero, in: self)
            endNavigationIfNeeded()
        default: break
        }
    }

    @objc private func didTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onWorldTap(snapshot.viewport.worldPoint(from: gesture.location(in: self), in: bounds.size))
    }

    @objc private func didPointerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        canvas.becomeFirstResponder()
        onPointerWorldTap(snapshot.viewport.worldPoint(from: gesture.location(in: self), in: bounds.size))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let navigationPans = [pan, pointerPan, scrollPan]
        return (navigationPans.contains(where: { gestureRecognizer === $0 }) && otherGestureRecognizer === pinch) ||
            (gestureRecognizer === pinch && navigationPans.contains(where: { otherGestureRecognizer === $0 }))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === scrollPan { return !isUsingTool && shapeStart == nil }
        if gestureRecognizer === shapePan { return style.tool.isShape && !style.readOnly }
        if gestureRecognizer === tap { return style.readOnly || style.tool == .navigate || !style.fingerDrawing }
        return shapeStart == nil
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { onPencilDoubleTap() }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended, UIPencilInteraction.preferredSqueezeAction != .ignore,
              !style.readOnly else { return }
        flushEdits()
        onPencilSqueeze()
    }

    // MARK: Commands, selection, and undo

    private func perform(_ action: NNCanvasAction) {
        flushEdits()
        switch action {
        case .undo:
            guard !style.readOnly, let previous = undoStack.popLast() else { return }
            redoStack.append(snapshot.records)
            snapshot.records = previous
            snapshot.revision &+= 1
            index.rebuild(snapshot.records)
            rebuildProjection()
        case .redo:
            guard !style.readOnly, let next = redoStack.popLast() else { return }
            undoStack.append(snapshot.records)
            snapshot.records = next
            snapshot.revision &+= 1
            index.rebuild(snapshot.records)
            rebuildProjection()
        case .home:
            snapshot.viewport = NNViewport()
            rebuildProjection()
        case .goTo(let viewport):
            snapshot.viewport = viewport.sanitized
            rebuildProjection()
        case .fit:
            let rect = snapshot.records.filter(\.isGeometricallyValid).reduce(CGRect.null) { $0.union($1.worldBounds) }
            fit(rect)
        case .fitRect(let rect): fit(rect)
        case .zoomIn:
            snapshot.viewport.scale = min(NNViewport.maximumScale, snapshot.viewport.scale * 1.5)
            rebuildProjection()
        case .zoomOut:
            snapshot.viewport.scale = max(NNViewport.minimumScale, snapshot.viewport.scale / 1.5)
            rebuildProjection()
        case .clearSelection:
            rebuildProjection()
        case .deleteSelection:
            guard !style.readOnly else { return }
            canvas.becomeFirstResponder()
            let selector = #selector(UIResponderStandardEditActions.delete(_:))
            if canvas.canPerformAction(selector, withSender: nil) {
                _ = UIApplication.shared.sendAction(selector, to: canvas, from: nil, for: nil)
            }
        case .clear:
            guard !style.readOnly, !snapshot.records.isEmpty else { return }
            recordUndo(snapshot.records)
            snapshot.records.removeAll()
            snapshot.revision &+= 1
            index.rebuild([])
            rebuildProjection()
        case .insertDrawing(let drawing):
            guard !style.readOnly else { return }
            appendDrawing(drawing)
            return
        }
        publish()
    }

    private func fit(_ rect: CGRect) {
        guard !rect.isNull, !rect.isInfinite, rect.width.isFinite, rect.height.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            snapshot.viewport = NNViewport()
            rebuildProjection()
            return
        }
        let horizontal = Double(max(80, bounds.width - 96)) / max(1, Double(rect.width))
        let vertical = Double(max(80, bounds.height - 96)) / max(1, Double(rect.height))
        snapshot.viewport = NNViewport(x: Double(rect.midX), y: Double(rect.midY),
                                      scale: min(horizontal, vertical)).sanitized
        rebuildProjection()
    }

    // MARK: Shape tools

    @objc private func didDrawShape(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            flushEdits()
            shapeStart = point
        case .changed:
            guard let start = shapeStart else { return }
            let paths = shapePaths(from: start, to: point)
            let preview = UIBezierPath()
            for points in paths {
                guard let first = points.first else { continue }
                preview.move(to: first)
                points.dropFirst().forEach { preview.addLine(to: $0) }
            }
            shapeLayer.strokeColor = style.color.withAlphaComponent(style.opacity).cgColor
            shapeLayer.lineWidth = style.width
            shapeLayer.path = preview.cgPath
        case .ended:
            guard let start = shapeStart else { return }
            shapeStart = nil
            shapeLayer.path = nil
            let paths = shapePaths(from: start, to: point)
            let strokes = paths.compactMap { points -> PKStroke? in
                guard points.count > 1 else { return nil }
                let controlPoints = points.enumerated().map { index, point in
                    PKStrokePoint(location: point, timeOffset: Double(index) * 0.005,
                                  size: CGSize(width: style.width, height: style.width),
                                  opacity: style.opacity, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
                return PKStroke(ink: PKInk(.monoline, color: style.color), path: path)
            }
            appendDrawing(PKDrawing(strokes: strokes))
        case .cancelled, .failed:
            shapeStart = nil
            shapeLayer.path = nil
        default: break
        }
    }

    private func appendDrawing(_ drawing: PKDrawing) {
        guard !drawing.strokes.isEmpty else { return }
        let before = snapshot.records
        let drawing = constrainedDrawing(drawing, viewport: snapshot.viewport, size: bounds.size, preserveExisting: false)
        for stroke in drawing.strokes {
            if let record = NNInkRecord.capture(stroke, viewport: snapshot.viewport, size: bounds.size) {
                snapshot.records.append(record)
            }
        }
        guard before != snapshot.records else { return }
        recordUndo(before)
        snapshot.revision &+= 1
        index.rebuild(snapshot.records)
        rebuildProjection()
        publish()
        onDrawingSettled(canvas.drawing.strokes, snapshot.viewport, bounds.size)
    }

    private func shapePaths(from start: CGPoint, to end: CGPoint) -> [[CGPoint]] {
        func segment(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            let distance = hypot(b.x - a.x, b.y - a.y)
            let count = max(2, min(512, Int(ceil(distance / 6))))
            return (0...count).map { i in
                let t = CGFloat(i) / CGFloat(count)
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch style.tool {
        case .rectangle:
            let a = CGPoint(x: rect.minX, y: rect.minY)
            let b = CGPoint(x: rect.maxX, y: rect.minY)
            let c = CGPoint(x: rect.maxX, y: rect.maxY)
            let d = CGPoint(x: rect.minX, y: rect.maxY)
            return [segment(a, b), segment(b, c), segment(c, d), segment(d, a)]
        case .ellipse:
            return [(0...96).map { i in
                let angle = Double(i) / 96 * 2 * Double.pi
                return CGPoint(x: rect.midX + rect.width / 2 * cos(angle),
                               y: rect.midY + rect.height / 2 * sin(angle))
            }]
        case .arrow:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = min(28, max(10, hypot(end.x - start.x, end.y - start.y) * 0.2))
            let first = CGPoint(x: end.x - length * cos(angle - .pi / 6),
                                y: end.y - length * sin(angle - .pi / 6))
            let second = CGPoint(x: end.x - length * cos(angle + .pi / 6),
                                 y: end.y - length * sin(angle + .pi / 6))
            return [segment(start, end), segment(first, end), segment(end, second)]
        default: return [segment(start, end)]
        }
    }
}

@MainActor
private final class NNCanvasBackdropView: UIView {
    var render: (CGContext, CGSize) -> Void = { _, _ in }
    var clearsToPaper = true
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        if clearsToPaper {
            UIColor.systemBackground.setFill()
            context.fill(bounds)
        } else { context.clear(bounds) }
        render(context, bounds.size)
    }
}

@MainActor
private final class NNPencilCanvasView: PKCanvasView {
    var inkHitPath: UIBezierPath?
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && (inkHitPath?.contains(point) ?? true)
    }
    private let isolatedUndo = UndoManager()
    var onUndo: () -> Void = {}
    var onRedo: () -> Void = {}
    override var undoManager: UndoManager? { isolatedUndo }
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: NNL("Undo"), action: #selector(undoInk), input: "z", modifierFlags: .command),
         UIKeyCommand(title: NNL("Redo"), action: #selector(redoInk), input: "z", modifierFlags: [.command, .shift])]
    }
    @objc private func undoInk() { onUndo() }
    @objc private func redoInk() { onRedo() }
}


// MARK: - SOURCE: NNExportPlan.swift

import Foundation

// MARK: - Bounded PDF pagination, independent of UIKit and interactive zoom

/// Plans letter-sized export cameras without the interactive camera's zoom clamp.
///
/// Preferred PDF/page rectangles retain their order and each get one output page
/// when every content rectangle fits entirely on one of them. Otherwise the plan
/// covers the union of bounds, content, and preferred pages with a continuous
/// grid. Ordinary notes keep 1 world point = 1 PDF point when the page budget
/// permits. A complete drawing smaller than 4 world points is enlarged to a
/// readable single page with a 32-point margin (less on very small output pages).
///
/// Export is capped at 100 pages. Invalid or unreasonable inputs return a single
/// safe overview instead of an empty result, an unbounded loop, or an Int trap.
/// This fallback cannot represent NaN, infinite, or sub-precision geometry.
/// Render the returned raw camera: do not apply NNViewport.sanitized to it.
enum NNExportPlan {
    private static let defaultPageSize = CGSize(width: 612, height: 792)
    private static let hardPageLimit = 100
    private static let maximumInputRectangles = 200_000
    private static let coordinateLimit: CGFloat = 1e18
    private static let minimumExtent: CGFloat = 1e-12

    static func cameras(
        bounds: CGRect,
        preferredPages: [CGRect],
        content: [CGRect],
        pageSize: CGSize = CGSize(width: 612, height: 792),
        maximumPages: Int = 100
    ) -> [NNViewport] {
        let validPageSize = isUsablePageSize(pageSize)
        let outputSize = validPageSize ? pageSize : defaultPageSize
        // Avoid walking enormous caller-owned arrays just to construct a fallback.
        guard preferredPages.count <= maximumInputRectangles,
              content.count <= maximumInputRectangles,
              preferredPages.count <= maximumInputRectangles - content.count else {
            return [overview(of: bounds, pageSize: outputSize)]
        }
        let coverage = unionOfUsableRectangles(bounds: bounds, preferredPages: preferredPages, content: content)
        guard validPageSize, (1...hardPageLimit).contains(maximumPages),
              isUsableRect(bounds), preferredPages.allSatisfy(isUsableRect),
              content.allSatisfy(isUsableRect), isUsableRect(coverage) else {
            return [overview(of: coverage, pageSize: outputSize)]
        }

        if !preferredPages.isEmpty, preferredPages.count <= maximumPages,
           content.allSatisfy({ item in preferredPages.contains { contains($0, item) } }) {
            // Do not add a compulsory margin to imported PDFs. The drawing
            // transform itself preserves the original page's aspect ratio.
            return preferredPages.map { fittedCamera($0, pageSize: outputSize, margin: 0, mayEnlarge: true) }
        }

        if max(coverage.width, coverage.height) < 4 {
            let margin = min(32, min(outputSize.width, outputSize.height) * 0.1)
            return [fittedCamera(coverage, pageSize: outputSize, margin: margin, mayEnlarge: true)]
        }

        var scale = 1.0
        let naturalColumns = ceil(Double(coverage.width / outputSize.width))
        let naturalRows = ceil(Double(coverage.height / outputSize.height))
        if naturalColumns * naturalRows > Double(maximumPages) {
            // Enumerating at most 100 possible column counts finds a useful
            // aspect-aware fit without repeated halving or an unbounded loop.
            // For a chosen column count, using all available rows cannot reduce
            // its best scale. Redundant rows are removed by the final ceil below.
            var bestScale = 0.0
            for columns in 1...maximumPages {
                let rows = maximumPages / columns
                let widthScale = Double(columns) * Double(outputSize.width) / Double(coverage.width)
                let heightScale = Double(rows) * Double(outputSize.height) / Double(coverage.height)
                bestScale = max(bestScale, min(1, widthScale, heightScale))
            }
            guard bestScale.isFinite, bestScale > 0 else {
                return [overview(of: coverage, pageSize: outputSize)]
            }
            // A few ulps avoid a mathematically integral tile count rounding up
            // to an extra row/column. This changes scale by less than 2e-15.
            scale = bestScale
            for _ in 0..<8 { scale = scale.nextDown }
        }

        let columnsValue = ceil(Double(coverage.width) * scale / Double(outputSize.width))
        let rowsValue = ceil(Double(coverage.height) * scale / Double(outputSize.height))
        guard scale.isFinite, scale > 0, columnsValue.isFinite, rowsValue.isFinite,
              columnsValue >= 1, rowsValue >= 1,
              columnsValue <= Double(maximumPages), rowsValue <= Double(maximumPages),
              columnsValue * rowsValue <= Double(maximumPages) else {
            return [overview(of: coverage, pageSize: outputSize)]
        }
        // Conversion is safe only after the finite/budget checks above.
        let columns = Int(columnsValue)
        let rows = Int(rowsValue)
        let worldWidth = Double(outputSize.width) / scale
        let worldHeight = Double(outputSize.height) / scale
        let originX = Double(coverage.midX) - Double(columns) * worldWidth / 2
        let originY = Double(coverage.midY) - Double(rows) * worldHeight / 2
        guard worldWidth.isFinite, worldHeight.isFinite, originX.isFinite, originY.isFinite else {
            return [overview(of: coverage, pageSize: outputSize)]
        }
        var result: [NNViewport] = []
        result.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                result.append(NNViewport(
                    x: originX + (Double(column) + 0.5) * worldWidth,
                    y: originY + (Double(row) + 0.5) * worldHeight,
                    scale: scale
                ))
            }
        }
        return result
    }

    private static func overview(of rect: CGRect, pageSize: CGSize) -> NNViewport {
        guard isUsableRect(rect) else { return NNViewport() }
        return fittedCamera(rect, pageSize: pageSize, margin: 0, mayEnlarge: false)
    }

    private static func fittedCamera(_ rect: CGRect, pageSize: CGSize,
                                     margin: CGFloat, mayEnlarge: Bool) -> NNViewport {
        let widthScale = Double((pageSize.width - 2 * margin) / rect.width)
        let heightScale = Double((pageSize.height - 2 * margin) / rect.height)
        let fit = min(widthScale, heightScale)
        let scale = mayEnlarge ? fit : min(1, fit)
        guard scale.isFinite, scale > 0 else { return NNViewport() }
        return NNViewport(x: Double(rect.midX), y: Double(rect.midY), scale: scale)
    }

    private static func unionOfUsableRectangles(bounds: CGRect, preferredPages: [CGRect], content: [CGRect]) -> CGRect {
        var result = isUsableRect(bounds) ? bounds : .null
        for rect in preferredPages where isUsableRect(rect) { result = result.union(rect) }
        for rect in content where isUsableRect(rect) { result = result.union(rect) }
        return result
    }

    private static func isUsablePageSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite
            && (1...100_000).contains(size.width) && (1...100_000).contains(size.height)
    }

    private static func isUsableRect(_ rect: CGRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width >= minimumExtent, rect.size.height >= minimumExtent,
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite,
              rect.maxX > rect.minX, rect.maxY > rect.minY else { return false }
        return abs(rect.minX) <= coordinateLimit && abs(rect.minY) <= coordinateLimit
            && abs(rect.maxX) <= coordinateLimit && abs(rect.maxY) <= coordinateLimit
    }

    private static func contains(_ page: CGRect, _ item: CGRect) -> Bool {
        // Relative floating-point slack only, never a fixed world-unit margin:
        // 0.1 world points could hide an entire deep-zoom annotation.
        let largestX = max(abs(page.minX), abs(page.maxX), abs(item.minX), abs(item.maxX))
        let largestY = max(abs(page.minY), abs(page.maxY), abs(item.minY), abs(item.maxY))
        let xSlack = min(largestX.ulp * 4, min(page.width, item.width) * 1e-10)
        let ySlack = min(largestY.ulp * 4, min(page.height, item.height) * 1e-10)
        return item.minX >= page.minX - xSlack && item.maxX <= page.maxX + xSlack
            && item.minY >= page.minY - ySlack && item.maxY <= page.maxY + ySlack
    }
}


// MARK: - SOURCE: NNDocuments.swift

import Foundation
import UIKit
import PDFKit
import UniformTypeIdentifiers
import Compression

// MARK: - Bounded document import and PDF rendering

/// These source strings belong in NeoApps.xcstrings. The presentation layer
/// localizes messageKey through NeoAppStrings, so errors follow the host language.
enum NNDocumentError: Error {
    case notRegularFile, tooLarge, readFailed, invalidPDF, lockedPDF, tooManyPages
    case invalidText, emptyDocument, legacyWord, invalidDOCX, unsupportedZIP
    case unsafeArchive, invalidXML, inflatedTooLarge, paginationFailed, wordContainsNoText

    var messageKey: String {
        switch self {
        case .notRegularFile: return "Choose a regular document file. Links and folders cannot be imported."
        case .tooLarge: return "This document exceeds the import size limit."
        case .readFailed: return "The document could not be read. Download it to Files and try again."
        case .invalidPDF: return "This PDF is damaged or has unsupported page dimensions."
        case .lockedPDF: return "Unlock this PDF before importing it."
        case .tooManyPages: return "This PDF has too many pages. Split it into smaller documents."
        case .invalidText: return "This text file is not valid UTF-8."
        case .emptyDocument: return "This document is empty."
        case .legacyWord: return "Legacy .doc files are not supported. Export the document as PDF or save it as .docx."
        case .invalidDOCX: return "This file is not a supported Word .docx document."
        case .unsupportedZIP: return "This Word document uses an unsupported or encrypted archive format. Export it as PDF."
        case .unsafeArchive: return "This Word document has inconsistent or unsafe archive entries. Export it as PDF."
        case .invalidXML: return "The document text could not be parsed safely. Export the document as PDF."
        case .inflatedTooLarge: return "The expanded document is too large. Export it as PDF or split it into smaller files."
        case .paginationFailed: return "The text could not be laid out within the page limit. Split it into smaller files."
        case .wordContainsNoText: return "No supported text was found in this Word document. Export it as PDF to preserve images and layout."
        }
    }
}

enum NNDocumentIO {
    static let maximumFileBytes = 100 * 1024 * 1024
    static let maximumTextBytes = 4 * 1024 * 1024
    static let maximumPDFPages = 2_000
    static let maximumGeneratedPages = 512

    /// Copies a selected file under NSFileCoordinator, then asks PDFKit to parse
    /// it. The host still performs its own validation when importing this copy.
    static func validatedPDFData(from url: URL) throws -> Data {
        let data = try readSelectedFile(url, maximumBytes: maximumFileBytes)
        guard let document = PDFDocument(data: data) else { throw NNDocumentError.invalidPDF }
        guard !document.isLocked else { throw NNDocumentError.lockedPDF }
        guard document.pageCount > 0 else { throw NNDocumentError.emptyDocument }
        guard document.pageCount <= maximumPDFPages else { throw NNDocumentError.tooManyPages }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let reference = page.pageRef else {
                throw NNDocumentError.invalidPDF
            }
            let media = reference.getBoxRect(.mediaBox)
            let crop = reference.getBoxRect(.cropBox).intersection(media)
            guard isUsablePageRect(media), isUsablePageRect(crop) else {
                throw NNDocumentError.invalidPDF
            }
        }
        return data
    }

    static func textFromURL(_ url: URL) throws -> String {
        let data = try readSelectedFile(url, maximumBytes: maximumTextBytes)
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw NNDocumentError.invalidText
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NNDocumentError.emptyDocument
        }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    /// Extracts the main document's text only. This does not preserve Word
    /// pagination, styles, images, equations, drawings, headers or footnotes.
    /// Convert this text using PDFData(fromPlainText:title:), then import that
    /// temporary PDF through context.importDocument; never bypass host storage.
    static func textFromDOCX(_ url: URL) throws -> String {
        if url.pathExtension.lowercased() == "doc" { throw NNDocumentError.legacyWord }
        let bytes = try readSelectedFile(url, maximumBytes: maximumFileBytes)
        let archive = try NNZIPArchive(data: bytes)
        let contentTypes = try archive.extract("[Content_Types].xml", maximumBytes: 512 * 1024)
        let typeDelegate = NNWordContentTypesDelegate()
        try parseXML(contentTypes, delegate: typeDelegate)
        guard typeDelegate.hasWordMainPart else { throw NNDocumentError.invalidDOCX }

        let relationships = try archive.extract("_rels/.rels", maximumBytes: 256 * 1024)
        let relationshipDelegate = NNWordRelationshipsDelegate()
        try parseXML(relationships, delegate: relationshipDelegate)
        guard relationshipDelegate.hasWordDocument else { throw NNDocumentError.invalidDOCX }

        let mainDocument = try archive.extract("word/document.xml", maximumBytes: 8 * 1024 * 1024)
        let textDelegate = NNWordTextDelegate(maximumOutputBytes: maximumTextBytes)
        try parseXML(mainDocument, delegate: textDelegate)
        guard textDelegate.sawDocument, textDelegate.sawBody else { throw NNDocumentError.invalidDOCX }
        let text = textDelegate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw NNDocumentError.wordContainsNoText }
        return text
    }

    /// A searchable, reflowed PDF with deterministic pagination. All text is
    /// laid out before rendering, so reaching the limit fails instead of silently
    /// dropping the end of a document. Call on the main actor because of TextKit.
    @MainActor
    static func PDFData(fromPlainText text: String, title: String) throws -> Data {
        guard text.utf8.count <= maximumTextBytes else { throw NNDocumentError.tooLarge }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NNDocumentError.emptyDocument
        }
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let bodyBounds = CGRect(x: 48, y: 68, width: 516, height: 674)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 5
        paragraph.lineBreakMode = .byWordWrapping
        let storage = NSTextStorage(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 12),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ])
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        layout.usesFontLeading = true
        let numberOfGlyphs = layout.numberOfGlyphs
        var ranges: [NSRange] = []
        var nextGlyph = 0
        while nextGlyph < numberOfGlyphs {
            guard ranges.count < maximumGeneratedPages else { throw NNDocumentError.paginationFailed }
            let container = NSTextContainer(size: bodyBounds.size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            layout.ensureLayout(for: container)
            let range = layout.glyphRange(for: container)
            guard range.length > 0, range.location == nextGlyph else { throw NNDocumentError.paginationFailed }
            ranges.append(range)
            nextGlyph = NSMaxRange(range)
        }
        guard !ranges.isEmpty else { throw NNDocumentError.paginationFailed }
        let headerParagraph = NSMutableParagraphStyle()
        headerParagraph.lineBreakMode = .byTruncatingTail
        let shortTitle = String(title.prefix(180))
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: shortTitle,
            kCGPDFContextCreator as String: "Neo Notes"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds, format: format)
        let result = renderer.pdfData { rendererContext in
            for (index, range) in ranges.enumerated() {
                rendererContext.beginPage()
                let context = rendererContext.cgContext
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(pageBounds)
                (shortTitle as NSString).draw(in: CGRect(x: 48, y: 30, width: 516, height: 22), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: UIColor.darkGray,
                    .paragraphStyle: headerParagraph
                ])
                layout.drawBackground(forGlyphRange: range, at: bodyBounds.origin)
                layout.drawGlyphs(forGlyphRange: range, at: bodyBounds.origin)
                let pageNumber = "\(index + 1) / \(ranges.count)" as NSString
                pageNumber.draw(at: CGPoint(x: 48, y: 762), withAttributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                    .foregroundColor: UIColor.gray
                ])
            }
        }
        guard result.count <= maximumFileBytes else { throw NNDocumentError.tooLarge }
        return result
    }

    /// PDF crop size after the page's built-in rotation. Degenerate pages return
    /// a zero size; callers should reject them or skip rendering.
    static func pageSize(_ page: PDFPage) -> CGSize {
        guard let reference = page.pageRef else { return .zero }
        let crop = reference.getBoxRect(.cropBox).intersection(reference.getBoxRect(.mediaBox))
        guard isUsablePageRect(crop) else { return .zero }
        let rotation = ((Int(reference.rotationAngle) % 360) + 360) % 360
        return rotation == 90 || rotation == 270
            ? CGSize(width: crop.height, height: crop.width)
            : crop.size
    }

    /// Draw into a UIKit (top-left-origin) context, including UIGraphicsPDFRenderer.
    /// getDrawingTransform already incorporates /Rotate: passing it again would
    /// double-rotate the page. This retains PDF vectors instead of taking a bitmap.
    static func drawPDFPage(_ page: PDFPage, in rect: CGRect, context: CGContext) {
        guard let reference = page.pageRef, !rect.isNull, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0, pageSize(page) != .zero else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        let destination = CGRect(origin: .zero, size: rect.size)
        let transform = reference.getDrawingTransform(.cropBox, rect: destination,
                                                     rotate: 0, preserveAspectRatio: true)
        context.concatenate(transform)
        context.drawPDFPage(reference)
    }

    private static func isUsablePageRect(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
            && rect.width <= 100_000 && rect.height <= 100_000
    }

    private static func readSelectedFile(_ url: URL, maximumBytes: Int) throws -> Data {
        guard url.isFileURL else { throw NNDocumentError.notRegularFile }
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        try validateRegularFile(url, maximumBytes: maximumBytes)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var outcome: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { coordinatedURL in
            outcome = Result {
                try validateRegularFile(coordinatedURL, maximumBytes: maximumBytes)
                let handle = try FileHandle(forReadingFrom: coordinatedURL)
                defer { try? handle.close() }
                var data = Data()
                while true {
                    // Read at most limit + 1 bytes even if the file grows after
                    // metadata validation. Never allocate from an untrusted size.
                    let requestSize = min(1024 * 1024, maximumBytes - data.count + 1)
                    guard requestSize > 0 else { throw NNDocumentError.tooLarge }
                    guard let chunk = try handle.read(upToCount: requestSize), !chunk.isEmpty else { break }
                    data.append(chunk)
                    guard data.count <= maximumBytes else { throw NNDocumentError.tooLarge }
                }
                guard !data.isEmpty else { throw NNDocumentError.emptyDocument }
                return data
            }
        }
        if coordinatorError != nil { throw NNDocumentError.readFailed }
        guard let outcome else { throw NNDocumentError.readFailed }
        do { return try outcome.get() }
        catch let error as NNDocumentError { throw error }
        catch { throw NNDocumentError.readFailed }
    }

    private static func validateRegularFile(_ url: URL, maximumBytes: Int) throws {
        do {
            // attributesOfItem inspects the item itself; do not resolve a link
            // into a regular target before making this check.
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let type = attributes[.type] as? FileAttributeType, type == .typeRegular else {
                throw NNDocumentError.notRegularFile
            }
            if let size = attributes[.size] as? NSNumber, size.int64Value > Int64(maximumBytes) {
                throw NNDocumentError.tooLarge
            }
        } catch let error as NNDocumentError { throw error }
        catch { throw NNDocumentError.readFailed }
    }

    private static func parseXML(_ data: Data, delegate: NNSafeXMLDelegate) throws {
        // OOXML uses UTF-8 or UTF-16. Reject DTDs before libxml can expand an
        // internal entity; disabling external resolution alone is insufficient.
        let decoded = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
        guard let decoded else { throw NNDocumentError.invalidXML }
        let upper = decoded.uppercased()
        guard !upper.contains("<!DOCTYPE"), !upper.contains("<!ENTITY") else {
            throw NNDocumentError.invalidXML
        }
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let succeeded = parser.parse()
        if let failure = delegate.failure { throw failure }
        guard succeeded, parser.parserError == nil, delegate.depth == 0 else { throw NNDocumentError.invalidXML }
    }
}

// MARK: - A deliberately restricted, read-only ZIP reader for OOXML

/// No archive member is ever written to disk. Metadata for every member is
/// checked; only the three needed XML members are inflated and CRC-verified.
/// ZIP64, encrypted archives, split archives, and exotic compression are refused.
private struct NNZIPArchive {
    private struct Entry {
        let name: String
        let method: UInt16
        let checksum: UInt32
        let compressedSize: Int
        let expandedSize: Int
        let dataOffset: Int
        let recordRange: Range<Int>
    }

    private let data: Data
    private let entries: [String: Entry]

    init(data: Data) throws {
        guard data.count >= 22, data.count <= NNDocumentIO.maximumFileBytes else {
            throw NNDocumentError.invalidDOCX
        }
        self.data = data
        let reader = NNZIPBytes(data: data)
        let earliestEndRecord = max(0, data.count - 22 - 65_535)
        var endRecord: Int?
        for offset in stride(from: data.count - 22, through: earliestEndRecord, by: -1) {
            if try reader.u32(offset) == 0x06054b50 {
                let commentLength = Int(try reader.u16(offset + 20))
                if offset + 22 + commentLength == data.count { endRecord = offset; break }
            }
        }
        guard let endRecord else { throw NNDocumentError.invalidDOCX }
        let disk = try reader.u16(endRecord + 4)
        let directoryDisk = try reader.u16(endRecord + 6)
        let diskEntries = try reader.u16(endRecord + 8)
        let count = try reader.u16(endRecord + 10)
        let directorySize32 = try reader.u32(endRecord + 12)
        let directoryOffset32 = try reader.u32(endRecord + 16)
        guard disk == 0, directoryDisk == 0, diskEntries == count,
              count != UInt16.max, directorySize32 != UInt32.max, directoryOffset32 != UInt32.max else {
            throw NNDocumentError.unsupportedZIP
        }
        guard count > 0, count <= 10_000 else { throw NNDocumentError.unsafeArchive }
        let directoryOffset = Int(directoryOffset32)
        let directoryEnd = directoryOffset + Int(directorySize32)
        guard directoryOffset < endRecord, directoryEnd == endRecord else {
            throw NNDocumentError.unsafeArchive
        }
        var cursor = directoryOffset
        var parsed: [String: Entry] = [:]
        var canonicalNames: Set<String> = []
        var totalExpanded: Int64 = 0
        var ranges: [Range<Int>] = []
        for _ in 0..<Int(count) {
            try reader.require(cursor, length: 46, before: directoryEnd)
            guard try reader.u32(cursor) == 0x02014b50 else { throw NNDocumentError.unsafeArchive }
            let madeBy = try reader.u16(cursor + 4)
            let version = try reader.u16(cursor + 6)
            let flags = try reader.u16(cursor + 8)
            let method = try reader.u16(cursor + 10)
            let checksum = try reader.u32(cursor + 16)
            let compressed32 = try reader.u32(cursor + 20)
            let expanded32 = try reader.u32(cursor + 24)
            let nameLength = Int(try reader.u16(cursor + 28))
            let extraLength = Int(try reader.u16(cursor + 30))
            let commentLength = Int(try reader.u16(cursor + 32))
            let memberDisk = try reader.u16(cursor + 34)
            let externalAttributes = try reader.u32(cursor + 38)
            let localOffset32 = try reader.u32(cursor + 42)
            guard version <= 20, memberDisk == 0, (method == 0 || method == 8),
                  flags & ~UInt16(0x080e) == 0,
                  compressed32 != UInt32.max, expanded32 != UInt32.max,
                  localOffset32 != UInt32.max else { throw NNDocumentError.unsupportedZIP }
            guard nameLength > 0, nameLength <= 1_024 else { throw NNDocumentError.unsafeArchive }
            let fullLength = 46 + nameLength + extraLength + commentLength
            try reader.require(cursor, length: fullLength, before: directoryEnd)
            let nameBytes = try reader.bytes(cursor + 46, length: nameLength)
            guard let name = String(data: nameBytes, encoding: .utf8), Self.isSafeName(name) else {
                throw NNDocumentError.unsafeArchive
            }
            let canonical = name.precomposedStringWithCanonicalMapping.lowercased()
            guard canonicalNames.insert(canonical).inserted else { throw NNDocumentError.unsafeArchive }
            try Self.validateExtraFields(reader, offset: cursor + 46 + nameLength, length: extraLength)
            if madeBy >> 8 == 3 {
                let fileType = (externalAttributes >> 16) & 0xf000
                guard fileType == 0 || fileType == 0x8000 || fileType == 0x4000 else {
                    throw NNDocumentError.unsafeArchive
                }
                guard fileType != 0x4000 || name.hasSuffix("/") else { throw NNDocumentError.unsafeArchive }
            }
            let compressed = Int(compressed32)
            let expanded = Int(expanded32)
            guard compressed <= NNDocumentIO.maximumFileBytes, expanded <= 128 * 1024 * 1024 else {
                throw NNDocumentError.inflatedTooLarge
            }
            totalExpanded += Int64(expanded)
            guard totalExpanded <= 256 * 1024 * 1024 else { throw NNDocumentError.inflatedTooLarge }
            guard expanded == 0 || (compressed > 0 && Int64(expanded) <= Int64(compressed) * 200) else {
                throw NNDocumentError.inflatedTooLarge
            }
            if method == 0, compressed != expanded { throw NNDocumentError.unsafeArchive }
            if method == 0, flags & 0x0006 != 0 { throw NNDocumentError.unsupportedZIP }
            if name.hasSuffix("/"), expanded != 0 { throw NNDocumentError.unsafeArchive }

            let localOffset = Int(localOffset32)
            try reader.require(localOffset, length: 30, before: directoryOffset)
            guard try reader.u32(localOffset) == 0x04034b50,
                  try reader.u16(localOffset + 4) == version,
                  try reader.u16(localOffset + 6) == flags,
                  try reader.u16(localOffset + 8) == method else { throw NNDocumentError.unsafeArchive }
            let localCRC = try reader.u32(localOffset + 14)
            let localCompressed = try reader.u32(localOffset + 18)
            let localExpanded = try reader.u32(localOffset + 22)
            let localNameLength = Int(try reader.u16(localOffset + 26))
            let localExtraLength = Int(try reader.u16(localOffset + 28))
            guard localNameLength == nameLength else { throw NNDocumentError.unsafeArchive }
            let headerLength = 30 + localNameLength + localExtraLength
            try reader.require(localOffset, length: headerLength, before: directoryOffset)
            guard try reader.bytes(localOffset + 30, length: localNameLength) == nameBytes else {
                throw NNDocumentError.unsafeArchive
            }
            try Self.validateExtraFields(reader, offset: localOffset + 30 + localNameLength, length: localExtraLength)
            let dataOffset = localOffset + headerLength
            try reader.require(dataOffset, length: compressed, before: directoryOffset)
            var recordEnd = dataOffset + compressed
            if flags & 0x0008 != 0 {
                guard (localCRC == 0 || localCRC == checksum),
                      (localCompressed == 0 || localCompressed == compressed32),
                      (localExpanded == 0 || localExpanded == expanded32) else {
                    throw NNDocumentError.unsafeArchive
                }
                try reader.require(recordEnd, length: 12, before: directoryOffset)
                let hasSignature = try reader.u32(recordEnd) == 0x08074b50
                let descriptor = recordEnd + (hasSignature ? 4 : 0)
                try reader.require(descriptor, length: 12, before: directoryOffset)
                guard try reader.u32(descriptor) == checksum,
                      try reader.u32(descriptor + 4) == compressed32,
                      try reader.u32(descriptor + 8) == expanded32 else {
                    throw NNDocumentError.unsafeArchive
                }
                recordEnd = descriptor + 12
            } else {
                guard localCRC == checksum, localCompressed == compressed32, localExpanded == expanded32 else {
                    throw NNDocumentError.unsafeArchive
                }
            }
            let range = localOffset..<recordEnd
            ranges.append(range)
            parsed[name] = Entry(name: name, method: method, checksum: checksum,
                                 compressedSize: compressed, expandedSize: expanded,
                                 dataOffset: dataOffset, recordRange: range)
            cursor += fullLength
        }
        guard cursor == directoryEnd else { throw NNDocumentError.unsafeArchive }
        let sortedRanges = ranges.sorted { $0.lowerBound < $1.lowerBound }
        for index in 1..<sortedRanges.count {
            guard sortedRanges[index - 1].upperBound <= sortedRanges[index].lowerBound else {
                throw NNDocumentError.unsafeArchive
            }
        }
        self.entries = parsed
    }

    func extract(_ name: String, maximumBytes: Int) throws -> Data {
        guard let entry = entries[name], !name.hasSuffix("/") else { throw NNDocumentError.invalidDOCX }
        guard entry.expandedSize > 0 else { throw NNDocumentError.invalidDOCX }
        guard entry.expandedSize <= maximumBytes else { throw NNDocumentError.inflatedTooLarge }
        let compressed = data.subdata(in: entry.dataOffset..<(entry.dataOffset + entry.compressedSize))
        let output: Data
        if entry.method == 0 {
            output = compressed
        } else {
            output = try Self.inflate(compressed, expectedBytes: entry.expandedSize)
        }
        guard output.count == entry.expandedSize, Self.crc32(output) == entry.checksum else {
            throw NNDocumentError.unsafeArchive
        }
        return output
    }

    private static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains(":"),
              !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        var components = name.split(separator: "/", omittingEmptySubsequences: false)
        if name.hasSuffix("/") { components.removeLast() }
        return !components.isEmpty && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func validateExtraFields(_ reader: NNZIPBytes, offset: Int, length: Int) throws {
        var cursor = offset
        let end = offset + length
        while cursor < end {
            try reader.require(cursor, length: 4, before: end)
            let identifier = try reader.u16(cursor)
            let count = Int(try reader.u16(cursor + 2))
            try reader.require(cursor + 4, length: count, before: end)
            guard identifier != 0x0001, identifier != 0x9901 else { throw NNDocumentError.unsupportedZIP }
            cursor += 4 + count
        }
    }

    private static func inflate(_ data: Data, expectedBytes: Int) throws -> Data {
        // COMPRESSION_ZLIB is raw RFC1951 DEFLATE, matching ZIP method 8.
        // One extra byte makes a false, undersized uncompressed length detectable.
        guard !data.isEmpty, expectedBytes > 0, expectedBytes <= 8 * 1024 * 1024 else {
            throw NNDocumentError.inflatedTooLarge
        }
        var output = [UInt8](repeating: 0, count: expectedBytes + 1)
        let actualCount = try data.withUnsafeBytes { rawSource -> Int in
            guard let source = rawSource.bindMemory(to: UInt8.self).baseAddress else {
                throw NNDocumentError.invalidDOCX
            }
            return try output.withUnsafeMutableBufferPointer { destination -> Int in
                guard let destinationAddress = destination.baseAddress else { throw NNDocumentError.invalidDOCX }
                var stream = compression_stream(
                    dst_ptr: destinationAddress, dst_size: destination.count,
                    src_ptr: source, src_size: data.count, state: nil
                )
                let initialized = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
                guard initialized != COMPRESSION_STATUS_ERROR else { throw NNDocumentError.unsupportedZIP }
                defer { compression_stream_destroy(&stream) }
                stream.src_ptr = source
                stream.src_size = data.count
                stream.dst_ptr = destinationAddress
                stream.dst_size = destination.count
                while true {
                    let previousSource = stream.src_size
                    let previousDestination = stream.dst_size
                    let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let written = destination.count - stream.dst_size
                    guard written <= expectedBytes else { throw NNDocumentError.unsafeArchive }
                    if status == COMPRESSION_STATUS_END {
                        guard stream.src_size == 0, written == expectedBytes else { throw NNDocumentError.unsafeArchive }
                        return written
                    }
                    guard status == COMPRESSION_STATUS_OK, stream.dst_size > 0,
                          stream.src_size < previousSource || stream.dst_size < previousDestination else {
                        throw NNDocumentError.unsafeArchive
                    }
                }
            }
        }
        return Data(output.prefix(actualCount))
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var remainder = UInt32(value)
        for _ in 0..<8 { remainder = (remainder >> 1) ^ ((remainder & 1) == 1 ? 0xedb88320 : 0) }
        return remainder
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var checksum: UInt32 = 0xffffffff
        for byte in data { checksum = (checksum >> 8) ^ crcTable[Int((checksum ^ UInt32(byte)) & 0xff)] }
        return checksum ^ 0xffffffff
    }
}

private struct NNZIPBytes {
    let data: Data

    func require(_ offset: Int, length: Int, before end: Int? = nil) throws {
        let limit = min(end ?? data.count, data.count)
        guard offset >= 0, length >= 0, offset <= limit, length <= limit - offset else {
            throw NNDocumentError.unsafeArchive
        }
    }

    func u16(_ offset: Int) throws -> UInt16 {
        try require(offset, length: 2)
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    func u32(_ offset: Int) throws -> UInt32 {
        try require(offset, length: 4)
        return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    func bytes(_ offset: Int, length: Int) throws -> Data {
        try require(offset, length: length)
        return data.subdata(in: offset..<(offset + length))
    }
}

// MARK: - Restricted OOXML delegates: no entities, attachments or network access

private class NNSafeXMLDelegate: NSObject, XMLParserDelegate {
    var failure: NNDocumentError?
    var depth = 0
    private var elementCount = 0

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        depth += 1
        elementCount += 1
        if depth > 128 || elementCount > 1_000_000 { reject(parser, .invalidXML) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) { depth -= 1 }

    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        reject(parser, .invalidXML)
        return nil
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        reject(parser, .invalidXML)
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String,
                publicID: String?, systemID: String?) { reject(parser, .invalidXML) }

    func parser(_ parser: XMLParser, foundCharacters string: String) {}

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {}

    func reject(_ parser: XMLParser, _ error: NNDocumentError) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }
}

private final class NNWordContentTypesDelegate: NNSafeXMLDelegate {
    var hasWordMainPart = false

    override func parser(_ parser: XMLParser, didStartElement elementName: String,
                         namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        super.parser(parser, didStartElement: elementName, namespaceURI: namespaceURI, qualifiedName: qName, attributes: attributes)
        let namespace = "http://schemas.openxmlformats.org/package/2006/content-types"
        if depth == 1, elementName != "Types" || namespaceURI != namespace { reject(parser, .invalidDOCX) }
        if namespaceURI == namespace, elementName == "Override", attributes["PartName"] == "/word/document.xml" {
            guard attributes["ContentType"] == "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
                  !hasWordMainPart else { reject(parser, .invalidDOCX); return }
            hasWordMainPart = true
        }
    }
}

private final class NNWordRelationshipsDelegate: NNSafeXMLDelegate {
    var hasWordDocument = false

    override func parser(_ parser: XMLParser, didStartElement elementName: String,
                         namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        super.parser(parser, didStartElement: elementName, namespaceURI: namespaceURI, qualifiedName: qName, attributes: attributes)
        let namespace = "http://schemas.openxmlformats.org/package/2006/relationships"
        if depth == 1, elementName != "Relationships" || namespaceURI != namespace { reject(parser, .invalidDOCX) }
        guard namespaceURI == namespace, elementName == "Relationship" else { return }
        let validTypes = [
            "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument",
            "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
        ]
        guard validTypes.contains(attributes["Type"] ?? "") else { return }
        guard !hasWordDocument, attributes["TargetMode"] != "External",
              ["word/document.xml", "/word/document.xml"].contains(attributes["Target"] ?? "") else {
            reject(parser, .invalidDOCX); return
        }
        hasWordDocument = true
    }
}

private final class NNWordTextDelegate: NNSafeXMLDelegate {
    private let maximumOutputBytes: Int
    private var outputBytes = 0
    private var inText = false
    private var bodyDepth: Int?
    private var deletedDepth: Int?
    private(set) var text = ""
    private(set) var sawDocument = false
    private(set) var sawBody = false

    init(maximumOutputBytes: Int) { self.maximumOutputBytes = maximumOutputBytes }

    private func isWordNamespace(_ namespace: String?) -> Bool {
        namespace == "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
            || namespace == "http://purl.oclc.org/ooxml/wordprocessingml/main"
    }

    override func parser(_ parser: XMLParser, didStartElement elementName: String,
                         namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        super.parser(parser, didStartElement: elementName, namespaceURI: namespaceURI, qualifiedName: qName, attributes: attributes)
        if depth == 1 {
            guard elementName == "document", isWordNamespace(namespaceURI) else { reject(parser, .invalidDOCX); return }
            sawDocument = true
        }
        guard isWordNamespace(namespaceURI) else { return }
        if elementName == "body", depth == 2 {
            guard !sawBody else { reject(parser, .invalidDOCX); return }
            bodyDepth = depth
            sawBody = true
        }
        guard bodyDepth != nil else { return }
        if elementName == "del", deletedDepth == nil { deletedDepth = depth }
        guard deletedDepth == nil else { return }
        switch elementName {
        case "t": inText = true
        case "tab": append("\t", parser: parser)
        case "br", "cr": append("\n", parser: parser)
        default: break
        }
    }

    override func parser(_ parser: XMLParser, didEndElement elementName: String,
                         namespaceURI: String?, qualifiedName qName: String?) {
        defer { super.parser(parser, didEndElement: elementName, namespaceURI: namespaceURI, qualifiedName: qName) }
        guard isWordNamespace(namespaceURI) else { return }
        if deletedDepth == depth { deletedDepth = nil; return }
        guard bodyDepth != nil, deletedDepth == nil else { return }
        switch elementName {
        case "t": inText = false
        case "p": append("\n", parser: parser)
        case "tc":
            trimTrailing("\n")
            append("\t", parser: parser)
        case "tr":
            trimTrailing("\t")
            append("\n", parser: parser)
        case "body": bodyDepth = nil
        default: break
        }
    }

    override func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText, bodyDepth != nil, deletedDepth == nil { append(string, parser: parser) }
    }

    override func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard inText, bodyDepth != nil, deletedDepth == nil else { return }
        guard let string = String(data: CDATABlock, encoding: .utf8) else { reject(parser, .invalidXML); return }
        append(string, parser: parser)
    }

    private func append(_ string: String, parser: XMLParser) {
        guard failure == nil else { return }
        let addition = string.utf8.count
        guard addition <= maximumOutputBytes - outputBytes else { reject(parser, .inflatedTooLarge); return }
        outputBytes += addition
        text.append(string)
    }

    private func trimTrailing(_ character: Character) {
        while text.last == character {
            text.removeLast()
            outputBytes -= 1 // Called only with ASCII newline and tab.
        }
    }
}


// MARK: - SOURCE: NNRecognition.swift

import Foundation
import UIKit
import PencilKit
@preconcurrency import Vision

// MARK: - Local handwriting recognition
// This layer returns recognized text, never an unqualified mathematical truth.
// The caller should display the interpreted expression beside its answer and
// let people correct it. Two-dimensional fractions, matrices, and arbitrary
// superscripts are not a supported mathematical layout-recognition contract.

struct NNRecognizedLine: Sendable {
    var text: String
    /// Bounds in the SAME coordinates as the input strokes, not normalized
    /// recognition coordinates. These are the group's complete ink bounds.
    var bounds: CGRect
    /// Vision's real confidence, or nil because PKStrokeRecognizer does not
    /// publish a confidence score. No synthetic score is invented.
    var confidence: Float?
    /// A diagnostic identifier. Do not display it as an untranslated UI label.
    var method: String
}

// MARK: Portable handwritten-equals geometry
struct NNInkMathMark {
    var bounds: CGRect
    var horizontal: Bool
    var index: Int
}
struct NNInkEqualsMatch {
    var first: Int
    var second: Int
    var bounds: CGRect
    var trailing: Bool
}
enum NNInkEqualsGeometry {
    /// Detect two short parallel bars beside a line of handwriting. This is a
    /// trigger/crop decision, not mathematical OCR or a guessed numeric value.
    static func matches(_ marks: [NNInkMathMark]) -> [NNInkEqualsMatch] {
        let bars = marks.filter { $0.horizontal && valid($0.bounds) }
        guard bars.count >= 2, bars.count <= 384 else { return [] }
        var result: [NNInkEqualsMatch] = []
        for i in 0..<(bars.count - 1) {
            for j in (i + 1)..<bars.count {
                let a = bars[i], b = bars[j]
                let width = min(a.bounds.width, b.bounds.width)
                guard width > 0.000001,
                      max(a.bounds.width, b.bounds.width) <= width * 2.8 else { continue }
                let overlap = min(a.bounds.maxX, b.bounds.maxX) - max(a.bounds.minX, b.bounds.minX)
                let separation = abs(a.bounds.midY - b.bounds.midY)
                guard overlap >= width * 0.40,
                      separation >= width * 0.10,
                      separation <= max(a.bounds.width, b.bounds.width) * 1.25 else { continue }
                let area = a.bounds.union(b.bounds)
                let other = marks.filter { $0.index != a.index && $0.index != b.index && valid($0.bounds) }
                let preceding = other.filter { mark in
                    mark.bounds.maxX < area.minX - width * 0.06 &&
                    area.minX - mark.bounds.maxX <= max(mark.bounds.height * 8, width * 12) &&
                    abs(mark.bounds.midY - area.midY) <= max(mark.bounds.height * 0.65, area.height * 0.8)
                }
                guard !preceding.isEmpty else { continue }
                let hasFollowingInk = other.contains { mark in
                    mark.bounds.midX > area.maxX + width * 0.15 &&
                    abs(mark.bounds.midY - area.midY) <= max(mark.bounds.height * 0.8, area.height)
                }
                result.append(NNInkEqualsMatch(first: a.index, second: b.index,
                                              bounds: area, trailing: !hasFollowingInk))
            }
        }
        return result.sorted { $0.bounds.maxX > $1.bounds.maxX }
    }
    private static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.minX.isFinite && rect.minY.isFinite &&
            rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }
}
// MARK: End portable handwritten-equals geometry

enum NNRecognitionError: Error, LocalizedError {
    case tooManyStrokes
    case tooManyLines
    case invalidGeometry
    case imageCreationFailed

    var messageKey: String {
        switch self {
        case .tooManyStrokes: return "Select a smaller area to recognize."
        case .tooManyLines: return "Select fewer lines to recognize."
        case .invalidGeometry: return "This ink cannot be recognized at this scale."
        case .imageCreationFailed: return "The handwriting image could not be prepared."
        }
    }
    var errorDescription: String? { messageKey }
}

@MainActor
final class NNRecognitionService {
    private let vision = NNVisionRecognitionWorker()
    private var generation: UInt64 = 0

    func recognizeLines(
        _ strokes: [PKStroke],
        preferredLanguages: [String],
        onlyCalculations: Bool = false
    ) async throws -> [NNRecognizedLine] {
        generation &+= 1
        let activeGeneration = generation
        try Task.checkCancellation()
        let input = onlyCalculations ? calculationNeighborhood(strokes) : strokes
        guard input.count <= 3_000 else { throw NNRecognitionError.tooManyStrokes }
        guard !input.isEmpty else { return [] }
        let groups: [NNInkLineGroup]
        if onlyCalculations {
            groups = NNInkEquationRegions.regions(input).map { NNInkLineGroup(strokes: $0.strokes, bounds: $0.bounds) }
        } else {
            groups = try lineGroups(input)
        }
        var results: [NNRecognizedLine] = []

        #if NEO_HANDWRITING_SDK
        // A cancelled earlier run may still finish an internal recognition
        // operation. Give each run its own actor so it cannot replace the
        // drawing being analyzed by a newer run; reuse it across this run's
        // line groups only. `Any` accommodates an older deployment target.
        var pencilRecognizerStorage: Any?
        if #available(iOS 27.0, *) {
            let supported = PKStrokeRecognizer.supportedLanguages
            let languages = preferredLanguages
                .map { Locale.Language(identifier: $0) }
                .filter { supported.contains($0) }
            pencilRecognizerStorage = PKStrokeRecognizer(preferredLanguages: languages.isEmpty ? nil : languages)
        }
        #endif

        for group in groups {
            try verifyCurrent(activeGeneration)
            let signs = NNInkEqualsGeometry.matches(NNInkEquationRegions.marks(group.strokes))
            if onlyCalculations && signs.isEmpty { continue }
            let terminal = signs.first(where: \.trailing)
            var sourceGroup = group
            if let terminal {
                // OCR often drops '=', or reads its two bars as dashes. Crop
                // those known strokes out and append the actual written '='
                // after recognizing the expression to its left.
                sourceGroup.strokes = group.strokes.enumerated().filter {
                    $0.offset != terminal.first && $0.offset != terminal.second
                }.map(\.element)
                sourceGroup.bounds = sourceGroup.strokes.reduce(CGRect.null) { $0.union($1.renderBounds) }
            }
            guard !sourceGroup.strokes.isEmpty else { continue }
            let normalized = try normalizedDrawing(sourceGroup)
            func finishedText(_ text: String) -> String {
                var cleaned = NNMathOCRSource.normalized(text)
                if terminal != nil {
                    while cleaned.hasSuffix("=") { cleaned.removeLast(); cleaned = cleaned.trimmingCharacters(in: .whitespaces) }
                }
                return terminal == nil ? cleaned : cleaned + " ="
            }

            #if NEO_HANDWRITING_SDK
            if #available(iOS 27.0, *), let recognizer = pencilRecognizerStorage as? PKStrokeRecognizer {
                await recognizer.updateDrawing(normalized.drawing)
                try verifyCurrent(activeGeneration)
                let recognized = await recognizer.recognizedText(strokeIDs: nil)
                try verifyCurrent(activeGeneration)
                if let text = recognized?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    results.append(NNRecognizedLine(
                        text: finishedText(text), bounds: group.bounds, confidence: nil, method: "PencilKit"
                    ))
                    continue
                }
            }
            #endif

            if terminal != nil, let expression = NNInkArithmetic.expression(from: sourceGroup.strokes) {
                results.append(NNRecognizedLine(text: finishedText(expression), bounds: group.bounds,
                                               confidence: nil, method: "Ink geometry"))
                continue
            }

            // UIKit rendering stays on MainActor. Only immutable PNG Data is
            // sent to the Vision worker, avoiding unchecked transfer of UIKit
            // images or non-Sendable framework request instances.
            let imageData = try rasterData(normalized)
            try verifyCurrent(activeGeneration)
            let recognized = try await vision.recognize(imageData, languages: preferredLanguages)
            try verifyCurrent(activeGeneration)
            if let recognized {
                results.append(NNRecognizedLine(
                    text: finishedText(recognized.text), bounds: group.bounds,
                    confidence: recognized.confidence, method: "Vision"
                ))
            } else if terminal != nil {
                results.append(NNRecognizedLine(text: "", bounds: group.bounds,
                                               confidence: nil, method: "Unrecognized"))
            }
        }
        return results
    }

    /// Invalidates results in flight. A Vision request finishes its current
    /// bounded raster before observing cancellation; its result is discarded.
    func cancel() { generation &+= 1 }

    private func verifyCurrent(_ activeGeneration: UInt64) throws {
        try Task.checkCancellation()
        guard generation == activeGeneration else { throw CancellationError() }
    }

    private struct NNInkLineGroup {
        var strokes: [PKStroke]
        var bounds: CGRect
    }

    private struct NNNormalizedInk {
        var drawing: PKDrawing
        var size: CGSize
    }

    private func calculationNeighborhood(_ strokes: [PKStroke]) -> [PKStroke] {
        guard strokes.count > 2_500, let last = strokes.last else { return strokes }
        let anchor = last.renderBounds
        let halfHeight = max(80, anchor.width * 3, anchor.height * 2)
        let neighborhood = CGRect(x: anchor.minX - 2_000, y: anchor.midY - halfHeight,
                                  width: 4_000, height: halfHeight * 2)
        // A densely written page should still calculate the newly completed
        // line; it must not enqueue OCR for every old line on the page.
        return Array(strokes.filter { $0.renderBounds.intersects(neighborhood) }.suffix(2_500))
    }

    private func mathMarks(_ strokes: [PKStroke]) -> [NNInkMathMark] {
        strokes.enumerated().map { index, stroke in
            let count = stroke.path.count
            var pathBounds = CGRect.null
            if count > 1 {
                let step = max(1, count / 64)
                for i in stride(from: 0, to: count, by: step) {
                    let point = stroke.path[i].location.applying(stroke.transform)
                    pathBounds = pathBounds.union(CGRect(x: point.x, y: point.y, width: 0.000001, height: 0.000001))
                }
                let end = stroke.path[count - 1].location.applying(stroke.transform)
                pathBounds = pathBounds.union(CGRect(x: end.x, y: end.y, width: 0.000001, height: 0.000001))
            }
            let horizontal = count > 1 && !pathBounds.isNull && pathBounds.width > 0.000001 &&
                pathBounds.height <= pathBounds.width * 0.20 && stroke.renderBounds.width >= stroke.renderBounds.height * 1.6
            return NNInkMathMark(bounds: stroke.renderBounds, horizontal: horizontal, index: index)
        }
    }

    private func valid(_ bounds: CGRect) -> Bool {
        !bounds.isNull && !bounds.isInfinite &&
        bounds.minX.isFinite && bounds.minY.isFinite &&
        bounds.width.isFinite && bounds.height.isFinite &&
        bounds.width > 0 && bounds.height > 0
    }

    /// Spatial grouping is intentionally conservative: nearby overlapping ink
    /// is grouped into horizontal lines; widely separated columns remain apart.
    /// This is not a claim to recognize arbitrary two-dimensional math layouts.
    private func lineGroups(_ strokes: [PKStroke]) throws -> [NNInkLineGroup] {
        let items = try strokes.map { stroke -> (stroke: PKStroke, bounds: CGRect) in
            let bounds = stroke.renderBounds
            guard valid(bounds) else { throw NNRecognitionError.invalidGeometry }
            return (stroke, bounds)
        }
        let heights = items.map(\.bounds.height).sorted()
        let typicalHeight = heights[min(heights.count - 1, heights.count * 3 / 4)]
        guard typicalHeight > 0 else { throw NNRecognitionError.invalidGeometry }
        let centerTolerance = typicalHeight * 0.32
        let horizontalTolerance = typicalHeight * 8
        let geometryEpsilon = max(typicalHeight * 1e-9, CGFloat.leastNormalMagnitude)
        let sorted = items.sorted {
            // Full-height glyph strokes establish rows before dots, accents,
            // and crossbars. Exact comparisons give sort a strict ordering.
            if $0.bounds.height != $1.bounds.height {
                return $0.bounds.height > $1.bounds.height
            }
            if $0.bounds.midY != $1.bounds.midY {
                return $0.bounds.midY < $1.bounds.midY
            }
            return $0.bounds.minX < $1.bounds.minX
        }
        var groups: [NNInkLineGroup] = []
        for item in sorted {
            var bestIndex: Int?
            var bestScore = -CGFloat.greatestFiniteMagnitude
            for index in groups.indices {
                let candidate = groups[index].bounds
                let overlap = max(0, min(candidate.maxY, item.bounds.maxY) - max(candidate.minY, item.bounds.minY))
                let ratio = overlap / max(geometryEpsilon, min(candidate.height, item.bounds.height))
                let centerDistance = abs(candidate.midY - item.bounds.midY)
                let horizontalGap = max(0, max(candidate.minX, item.bounds.minX) - min(candidate.maxX, item.bounds.maxX))
                guard horizontalGap <= horizontalTolerance,
                      ratio >= 0.35 || centerDistance <= centerTolerance else { continue }
                // Prefer a strong y-overlap and, secondarily, the closest line.
                let score = ratio * 100 - centerDistance / typicalHeight - horizontalGap / (typicalHeight * 10)
                if score > bestScore { bestScore = score; bestIndex = index }
            }
            if let index = bestIndex {
                groups[index].strokes.append(item.stroke)
                groups[index].bounds = groups[index].bounds.union(item.bounds)
            } else {
                groups.append(NNInkLineGroup(strokes: [item.stroke], bounds: item.bounds))
                guard groups.count <= 64 else { throw NNRecognitionError.tooManyLines }
            }
        }
        return groups.sorted {
            if $0.bounds.minY != $1.bounds.minY {
                return $0.bounds.minY < $1.bounds.minY
            }
            return $0.bounds.minX < $1.bounds.minX
        }
    }

    private func normalizedDrawing(_ group: NNInkLineGroup) throws -> NNNormalizedInk {
        let bounds = group.bounds
        guard valid(bounds) else { throw NNRecognitionError.invalidGeometry }
        let padding: CGFloat = 8
        // Normalize one line to about 40 paper points, irrespective of canvas
        // zoom. Raster scale 2 below makes the longest side at most 2048 px.
        let scale = min(40 / bounds.height, (1024 - 2 * padding) / bounds.width)
        guard scale.isFinite, scale > 0 else { throw NNRecognitionError.invalidGeometry }
        let width = ceil(bounds.width * scale + 2 * padding)
        let height = ceil(bounds.height * scale + 2 * padding)
        guard width <= 1024, height <= 1024, width > 0, height > 0 else {
            throw NNRecognitionError.invalidGeometry
        }
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: padding - bounds.minX * scale,
            ty: padding - bounds.minY * scale
        )
        // Ink color has no semantic meaning for text recognition. Black makes
        // white/light strokes legible against the white OCR background while
        // retaining original paths, pressure-derived sizes, transforms, masks.
        let darkStrokes = group.strokes.map { stroke in
            var copy = stroke
            copy.ink = PKInk(stroke.ink.inkType, color: .black)
            return copy
        }
        let drawing = PKDrawing(strokes: darkStrokes).transformed(using: transform)
        return NNNormalizedInk(drawing: drawing, size: CGSize(width: width, height: height))
    }

    private func rasterData(_ ink: NNNormalizedInk) throws -> Data {
        let pixels = ink.size.width * ink.size.height * 4
        guard ink.size.width * 2 <= 2048, ink.size.height * 2 <= 2048,
              pixels <= 4_194_304 else { throw NNRecognitionError.invalidGeometry }
        let bounds = CGRect(origin: .zero, size: ink.size)
        let drawingImage = ink.drawing.image(from: bounds, scale: 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: ink.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            drawingImage.draw(in: bounds)
        }
        guard let data = image.pngData() else { throw NNRecognitionError.imageCreationFailed }
        return data
    }
}

private struct NNVisionRecognizedText: Sendable {
    var text: String
    var confidence: Float
}

private actor NNVisionRecognitionWorker {
    private struct NNTextFragment {
        var text: String
        var confidence: Float
        var bounds: CGRect
    }
    private struct NNTextRow {
        var fragments: [NNTextFragment]
        var bounds: CGRect
    }

    func recognize(_ data: Data, languages: [String]) throws -> NNVisionRecognizedText? {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.015
        let supported = try request.supportedRecognitionLanguages()
        let selected = languages.compactMap { requested in
            supported.first { $0.caseInsensitiveCompare(requested) == .orderedSame }
                ?? supported.first { $0.split(separator: "-").first == requested.split(separator: "-").first }
        }
        var orderedLanguages: [String] = []
        for language in selected where !orderedLanguages.contains(language) { orderedLanguages.append(language) }
        if !orderedLanguages.isEmpty { request.recognitionLanguages = orderedLanguages }
        let handler = VNImageRequestHandler(data: data, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()
        var rows: [NNTextRow] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let bounds = observation.boundingBox
            let fragment = NNTextFragment(text: text, confidence: candidate.confidence, bounds: bounds)
            if let rowIndex = rows.firstIndex(where: { row in
                let overlap = min(row.bounds.maxY, bounds.maxY) - max(row.bounds.minY, bounds.minY)
                return overlap >= min(row.bounds.height, bounds.height) * 0.35
            }) {
                rows[rowIndex].fragments.append(fragment)
                rows[rowIndex].bounds = rows[rowIndex].bounds.union(bounds)
            } else {
                rows.append(NNTextRow(fragments: [fragment], bounds: bounds))
            }
        }
        // Vision coordinates start at the lower left. Preserve multiple rows
        // instead of flattening a possible fraction into a guessed expression.
        rows.sort { $0.bounds.midY > $1.bounds.midY }
        let result = rows.map { row in
            row.fragments.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: " ")
        }.joined(separator: "\n")
        let confidence = rows.flatMap(\.fragments).map(\.confidence).min() ?? 0
        guard !result.isEmpty else { return nil }
        return NNVisionRecognizedText(text: result, confidence: confidence)
    }
}


// MARK: - SOURCE: NNTranscriptionCore.swift

// Local speech data and policy. Foundation-only so migration and safety rules
// can be exercised without an Apple SDK.
import Foundation

/// A stable, opaque namespace is kept by the existing account-scoped storage
/// API. It never derives a filesystem path from an account name or identifier.
enum NNSpeechStorageNamespace {
    enum Failure: Error { case corruptNamespace }
    static func resolve(read: () throws -> Data?, write: (Data) throws -> Void) throws -> UUID {
        if let data = try read() {
            guard data.count <= 64, let text = String(data: data, encoding: .utf8),
                  let identifier = UUID(uuidString: text) else { throw Failure.corruptNamespace }
            return identifier
        }
        let identifier = UUID()
        // Do not use the new directory until its account binding is durable.
        try write(Data(identifier.uuidString.utf8))
        return identifier
    }
}

struct NNTranscriptSegment: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
    var isValid: Bool {
        start.isFinite && end.isFinite && start >= 0 && end >= start
            && end <= 7_260 && text.utf8.count <= 32_768
    }
}

enum NNTranscriptionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case recordOnly, liveApple, liveWhisper, liveThenWhisper, afterRecording
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .recordOnly: return "Record only"
        case .liveApple: return "Live captions · system speech"
        case .liveWhisper: return "Live captions · Whisper"
        case .liveThenWhisper: return "Live now, refine afterward"
        case .afterRecording: return "Transcribe after recording"
        }
    }
    var usesAppleLive: Bool { self == .liveApple || self == .liveThenWhisper }
    var usesWhisperLive: Bool { self == .liveWhisper }
    var usesWhisperAfterward: Bool { self == .liveThenWhisper || self == .afterRecording }
    var usesWhisper: Bool { usesWhisperLive || usesWhisperAfterward }
    var hasLiveTranscript: Bool { usesAppleLive || usesWhisperLive }
}

struct NNTranscriptionPreferences: Codable, Equatable, Sendable {
    var mode: NNTranscriptionMode = .recordOnly
    var language = "en-CA"
    // Stored as stable IDs to keep the notebook format independent of an SDK.
    var liveWhisperModel = "base"
    var finalWhisperModel = "small"
    var acknowledgedLiveBatteryCost = false
    var acknowledgedWhisperLiveBatteryCost = false
    init() { }
    private enum CodingKeys: String, CodingKey {
        case mode, language, liveWhisperModel, finalWhisperModel, acknowledgedLiveBatteryCost, acknowledgedWhisperLiveBatteryCost
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(NNTranscriptionMode.self, forKey: .mode) ?? .recordOnly
        let value = try c.decodeIfPresent(String.self, forKey: .language) ?? "en-CA"
        language = value.hasPrefix("fr") ? "fr-CA" : "en-CA"
        let live = try c.decodeIfPresent(String.self, forKey: .liveWhisperModel) ?? "base"
        liveWhisperModel = ["base", "small"].contains(live) ? live : "base"
        let final = try c.decodeIfPresent(String.self, forKey: .finalWhisperModel) ?? "small"
        finalWhisperModel = ["base", "small", "largeV3Turbo"].contains(final) ? final : "small"
        acknowledgedLiveBatteryCost = try c.decodeIfPresent(Bool.self, forKey: .acknowledgedLiveBatteryCost) ?? false
        acknowledgedWhisperLiveBatteryCost = try c.decodeIfPresent(Bool.self, forKey: .acknowledgedWhisperLiveBatteryCost) ?? false
    }
}

struct NNClipTranscript: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case draft, complete, interrupted, awaitingRefinement }
    var language: String
    var engine: String
    var model: String?
    var segments: [NNTranscriptSegment]
    // Keep the first pass when a second model produces a revised transcript.
    var originalSegments: [NNTranscriptSegment]?
    var status: Status
    var updated = Date()
    var text: String { segments.map(\.text).joined(separator: " ") }
    var isValid: Bool {
        language.utf8.count <= 64 && engine.utf8.count <= 128 && (model?.utf8.count ?? 0) <= 128
            && Self.valid(segments) && Self.valid(originalSegments ?? [])
    }
    static func valid(_ segments: [NNTranscriptSegment]) -> Bool {
        guard segments.count <= 50_000, Set(segments.map(\.id)).count == segments.count,
              segments.allSatisfy(\.isValid) else { return false }
        return segments.reduce(0) { $0 + $1.text.utf8.count } <= 4_000_000
    }
}

struct NNSpeechDeviceSnapshot: Equatable, Sendable {
    enum Heat: Int, Sendable { case nominal, fair, serious, critical }
    var physicalMemory: UInt64
    var availableMemory: UInt64
    var heat: Heat
    var lowPowerMode: Bool
    var simulator = false
    // This is an engineering policy for a nominal RAM class, not an Apple
    // device list. Some physicalMemory values exclude a reserved OS region.
    static let eightGBClassMinimum: UInt64 = 7 * 1_024 * 1_024 * 1_024
    static let twelveGBClassMinimum: UInt64 = 10 * 1_024 * 1_024 * 1_024
    var supportsWhisperClass: Bool { physicalMemory >= Self.eightGBClassMinimum }
    func whisperBlockReason(requiredAvailableMemory: UInt64, largeModel: Bool,
                            live: Bool) -> String? {
        if !supportsWhisperClass { return "Whisper downloads require a device in the 8 GB memory class or higher." }
        if largeModel && physicalMemory < Self.twelveGBClassMinimum {
            return "This larger model requires a device in the 12 GB memory class or higher."
        }
        if largeModel && live { return "This model is available for transcription after recording only." }
        if heat == .serious || heat == .critical {
            return "Let the device cool before using Whisper. You can keep recording."
        }
        if availableMemory < requiredAvailableMemory {
            return "There is not enough memory available to run this model right now."
        }
        return nil
    }
}

/// Small-window captions are provisional. Adjacent windows may overlap; keep
/// earlier finalized words and trim only time-overlapping, repeated word runs.
/// This does not pretend to reconcile two conflicting recognition hypotheses.
enum NNTranscriptMerge {
    static func appending(_ incoming: [NNTranscriptSegment], offset: Double,
                          duration: Double, to existing: [NNTranscriptSegment]) -> [NNTranscriptSegment] {
        guard offset.isFinite, duration.isFinite, duration >= 0, offset >= 0 else { return existing }
        var output = existing
        for var segment in incoming where segment.isValid {
            segment.start = min(duration, max(0, segment.start + offset))
            segment.end = min(duration, max(segment.start, segment.end + offset))
            guard !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let last = output.last, segment.start < last.end {
                let old = last.text.split(whereSeparator: \.isWhitespace).map(String.init)
                var new = segment.text.split(whereSeparator: \.isWhitespace).map(String.init)
                let maximum = min(old.count, new.count, 24)
                if maximum > 0 {
                    for length in stride(from: maximum, through: 1, by: -1) {
                        if old.suffix(length).map(normalize) == new.prefix(length).map(normalize) {
                            new.removeFirst(length); break
                        }
                    }
                }
                guard !new.isEmpty else { continue }
                segment.text = new.joined(separator: " ")
                segment.start = min(segment.end, max(segment.start, last.end))
            }
            output.append(segment)
        }
        return Array(output.prefix(50_000))
    }
    private static func normalize(_ value: String) -> String {
        value.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}


// MARK: - SOURCE: NNWhisper.swift

// Optional, local-only speech recognition. Native dependency: WhisperKit 1.1.1.
// https://github.com/argmaxinc/argmax-oss-swift.git
// Exact source revision: 1bbc57cb7fe6410248a685b1c5a3c6d56adc2ed4
// No package is required for the rest of Neo Notes to compile.
import Foundation
import Combine
#if canImport(WhisperKit)
import WhisperKit
import AVFoundation
import CryptoKit
import NaturalLanguage
#endif

enum NNWhisperModelID: String, CaseIterable, Codable, Identifiable, Sendable {
    case base, small, largeV3Turbo
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .base: return "Whisper Base"
        case .small: return "Whisper Small"
        case .largeV3Turbo: return "Whisper Large v3 Turbo"
        }
    }
    // Exact pinned model + tokenizer bytes; Core ML specialization uses additional storage.
    var downloadBytes: Int64 {
        switch self {
        case .base: return 149_484_585
        case .small: return 489_252_581
        case .largeV3Turbo: return 629_482_970
        }
    }
    var requiredFreeDiskBytes: Int64 { downloadBytes * 2 + 256 * 1_024 * 1_024 }
    var allowsLive: Bool { self != .largeV3Turbo }
}

enum NNWhisperError: Error, LocalizedError, Sendable {
    case runtimeUnavailable, missingStorage, invalidStorage, consentRequired, busy
    case notInstalled, lowDiskSpace, damagedModel, unsupportedLanguage, invalidAudio
    var messageKey: String {
        switch self {
        case .runtimeUnavailable: return "This build does not include the optional Whisper engine."
        case .missingStorage: return "Speech model storage could not be opened. Tap Refresh to try again."
        case .invalidStorage: return "The speech model storage location is not valid."
        case .consentRequired: return "Confirm the speech model download before continuing."
        case .busy: return "Wait for the current speech model operation to finish."
        case .notInstalled: return "Download this speech model before using it."
        case .lowDiskSpace: return "There is not enough free storage to install this speech model."
        case .damagedModel: return "The speech model is incomplete or damaged. Remove it and download it again."
        case .unsupportedLanguage: return "This speech model does not support the selected language."
        case .invalidAudio: return "This recording cannot be opened for transcription."
        }
    }
    var errorDescription: String? { messageKey }
}

// An operation's cancellation flag is shared with synchronous WhisperKit callbacks.
// All mutable state is protected by the lock; it contains no audio or model objects.
private final class NNWhisperCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func check() throws { if isCancelled { throw CancellationError() }; try Task.checkCancellation() }
}

/// One instance per host profile. The caller performs the host permission request and
/// presents the download confirmation before `download(model:consent:)`.
/// The host must call `cancel()` synchronously when consent is revoked, then await
/// `cancelAndUnload()` before releasing a profile's storage or changing profiles.
/// Runtime/device eligibility belongs to the host policy, not a guessed model-name list.
@MainActor final class NNWhisperService: ObservableObject {
    static var isLinked: Bool {
        #if canImport(WhisperKit)
        return true
        #else
        return false
        #endif
    }
    @Published private(set) var hasStorage: Bool
    @Published private(set) var installed: Set<NNWhisperModelID> = []
    @Published private(set) var downloading: NNWhisperModelID?
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var isTranscribing = false
    @Published private(set) var transcriptionProgress = 0.0
    /// Conservative cache state for the host's admission policy. Nil means it
    /// must budget for a cold load, including during cancellation and failure.
    @Published private(set) var loadedModel: NNWhisperModelID?
    private var worker: NNWhisperWorker
    private var downloadTask: Task<Void, Error>?
    private var transcriptionTask: Task<[NNTranscriptSegment], Error>?
    private var removeTask: Task<Void, Error>?
    private var unloadTask: Task<Void, Never>?
    private var cancellation: NNWhisperCancellation?
    private var operationID: UUID?
    @Published private var isUnloading = false
    @Published private var isRemoving = false
    var isBusy: Bool { downloading != nil || isTranscribing || isUnloading || isRemoving }

    init(modelDirectory: URL?) {
        hasStorage = modelDirectory != nil
        worker = NNWhisperWorker(root: modelDirectory)
    }

    /// Retry storage after an account unlock or recoverable filesystem error.
    /// Never replace the worker while it is using a model or download staging.
    func provideStorage(_ directory: URL) {
        guard !hasStorage, !isBusy else { return }
        worker = NNWhisperWorker(root: directory)
        hasStorage = true
    }

    func refreshInstalled() async { installed = await worker.installedModels() }
    func isInstalled(_ model: NNWhisperModelID) -> Bool { installed.contains(model) }

    func download(model: NNWhisperModelID, consent: Bool) async throws {
        guard Self.isLinked else { throw NNWhisperError.runtimeUnavailable }
        guard consent else { throw NNWhisperError.consentRequired }
        guard !isBusy else { throw NNWhisperError.busy }
        guard hasStorage else { throw NNWhisperError.missingStorage }
        let id = UUID(), token = NNWhisperCancellation()
        operationID = id; cancellation = token; downloading = model; downloadProgress = 0
        let worker = self.worker
        let task = Task {
            try await worker.download(model: model, cancellation: token) { [weak self] value in
                Task { @MainActor in
                    guard let self, self.operationID == id, !token.isCancelled else { return }
                    self.downloadProgress = max(self.downloadProgress ?? 0, min(0.99, value))
                }
            }
        }
        downloadTask = task
        defer {
            if operationID == id {
                downloadTask = nil; cancellation = nil; operationID = nil
                downloading = nil; downloadProgress = nil
            }
        }
        do {
            try await withTaskCancellationHandler(operation: {
                try await task.value
                try token.check()
                installed.insert(model)
            }, onCancel: { token.cancel(); task.cancel() })
        } catch {
            // Cancellation can race the final atomic rename. Reflect the actual
            // install state rather than showing a completed install as absent.
            installed = await worker.installedModels()
            throw error
        }
    }

    func remove(model: NNWhisperModelID) async throws {
        guard !isBusy else { throw NNWhisperError.busy }
        isRemoving = true
        if loadedModel == model { loadedModel = nil }
        let worker = self.worker
        let task = Task { try await worker.remove(model: model) }
        removeTask = task
        defer { isRemoving = false; removeTask = nil }
        try await task.value
        installed.remove(model)
    }

    /// Progress is delivered on MainActor. Only final segments are returned; token
    /// hypotheses never append to the saved transcript. Times are relative to this
    /// input file. For a live chunk the caller adds the chunk's recording start time.
    /// A model stays loaded between successive chunks, with one job allowed at a time.
    func transcribeFile(
        url: URL, model: NNWhisperModelID, language: String,
        progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }
    ) async throws -> [NNTranscriptSegment] {
        guard Self.isLinked else { throw NNWhisperError.runtimeUnavailable }
        guard !isBusy else { throw NNWhisperError.busy }
        guard hasStorage else { throw NNWhisperError.missingStorage }
        let id = UUID(), token = NNWhisperCancellation()
        operationID = id; cancellation = token; isTranscribing = true; transcriptionProgress = 0
        if loadedModel != model { loadedModel = nil }
        progress(0)
        let worker = self.worker
        let task = Task {
            try await worker.transcribe(url: url, model: model, language: language, cancellation: token) { [weak self] value in
                Task { @MainActor in
                    guard let self, self.operationID == id, !token.isCancelled else { return }
                    self.transcriptionProgress = max(self.transcriptionProgress, min(0.99, value))
                    progress(self.transcriptionProgress)
                }
            }
        }
        transcriptionTask = task
        defer {
            if operationID == id {
                transcriptionTask = nil; cancellation = nil; operationID = nil; isTranscribing = false
            }
        }
        do {
            let segments = try await withTaskCancellationHandler(operation: {
                try await task.value
            }, onCancel: { token.cancel(); task.cancel() })
            try token.check()
            loadedModel = model
            transcriptionProgress = 1
            progress(1)
            return segments
        } catch {
            loadedModel = nil
            throw error
        }
    }

    /// Synchronous stop signal for permission revocation and microphone-stop hooks.
    /// Core ML work already submitted may finish its current evaluation before returning.
    func cancel() {
        loadedModel = nil
        cancellation?.cancel(); downloadTask?.cancel(); transcriptionTask?.cancel()
    }

    func cancelAndUnload() async {
        if let unloadTask { await unloadTask.value; return }
        isUnloading = true
        loadedModel = nil
        cancel()
        let download = downloadTask, transcription = transcriptionTask, removal = removeTask
        let worker = self.worker
        let task = Task {
            _ = try? await download?.value
            _ = try? await transcription?.value
            _ = try? await removal?.value
            await worker.unload()
        }
        unloadTask = task
        await task.value
        unloadTask = nil; isUnloading = false
    }
}

/// Filesystem and inference work never runs on MainActor. The service serializes all
/// mutating operations before actor suspension, so actor reentrancy cannot unload a
/// model while another job is decoding it.
private actor NNWhisperWorker {
    private let root: URL?
    #if canImport(WhisperKit)
    private var engine: WhisperKit?
    private var loadedModel: NNWhisperModelID?
    #endif
    init(root: URL?) { self.root = root?.standardizedFileURL.resolvingSymlinksInPath() }

    func installedModels() -> Set<NNWhisperModelID> {
        #if canImport(WhisperKit)
        guard let root = try? checkedRoot(create: false) else { return [] }
        return Set(NNWhisperModelID.allCases.filter {
            (try? validate(model: $0, at: modelFolder($0, root: root), hashes: false, cancellation: nil)) != nil
        })
        #else
        return []
        #endif
    }

    func download(model: NNWhisperModelID, cancellation: NNWhisperCancellation,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        #if canImport(WhisperKit)
        try cancellation.check()
        let root = try checkedRoot(create: true)
        // An interrupted foreground download can leave a staging directory after
        // process termination. This profile has only one service and no active job.
        for child in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let name = child.lastPathComponent
            guard name.hasPrefix("staging-"), UUID(uuidString: String(name.dropFirst(8))) != nil else { continue }
            let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            try ensureContained(child, under: root)
            try FileManager.default.removeItem(at: child)
        }
        let destination = modelFolder(model, root: root)
        try ensureContained(destination, under: root)
        if FileManager.default.fileExists(atPath: destination.path) {
            try validate(model: model, at: destination, hashes: true, cancellation: cancellation)
            progress(1); return
        }
        let capacity = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        guard let capacity, capacity >= model.requiredFreeDiskBytes else { throw NNWhisperError.lowDiskSpace }
        let stage = root.appendingPathComponent("staging-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        let hub = HubApiWrapper(downloadBase: stage, hfToken: "", endpoint: "https://huggingface.co", useBackgroundSession: false)
        let spec = NNWhisperPinnedAssets.spec(model)
        let modelFiles = spec.files.filter { $0.kind == .model }
        let tokenizerFiles = spec.files.filter { $0.kind == .tokenizer }
        // Exact names, repos and immutable revisions are embedded in this source.
        // Only Core ML data and tokenizer JSON assets are requested; no remote code.
        let modelSnapshot = try await hub.snapshot(
            from: .init(id: NNWhisperPinnedAssets.repository), revision: NNWhisperPinnedAssets.revision,
            matching: modelFiles.map { spec.folder + "/" + $0.path }
        ) { progress($0.fractionCompleted * 0.88) }
        try cancellation.check()
        let tokenizerSnapshot = try await hub.snapshot(
            from: .init(id: spec.tokenizerRepository), revision: spec.tokenizerRevision,
            matching: tokenizerFiles.map(\.path)
        ) { progress(0.88 + $0.fractionCompleted * 0.06) }
        try cancellation.check()
        try ensureContained(modelSnapshot, under: stage)
        try ensureContained(tokenizerSnapshot, under: stage)
        let prepared = stage.appendingPathComponent("prepared", isDirectory: true)
        try FileManager.default.createDirectory(at: prepared, withIntermediateDirectories: false)
        for asset in spec.files {
            try cancellation.check()
            let sourceBase = asset.kind == .model ? modelSnapshot.appendingPathComponent(spec.folder) : tokenizerSnapshot
            let source = try checkedChild(asset.path, under: sourceBase)
            let relative = (asset.kind == .model ? "model/" : "tokenizer/") + asset.path
            let target = try checkedChild(relative, under: prepared)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try verify(asset, file: source, hashes: true, cancellation: cancellation)
            // Move within the host volume, avoiding a second full model copy.
            try FileManager.default.moveItem(at: source, to: target)
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            #endif
        }
        let receipt = NNWhisperReceipt(model: model, sourceRevision: NNWhisperPinnedAssets.revision,
                                       tokenizerRevision: spec.tokenizerRevision)
        try JSONEncoder().encode(receipt).write(to: prepared.appendingPathComponent("receipt.json"), options: .atomic)
        // Validate the tokenizer locally before committing; no loader with a Hub fallback is used.
        _ = try await NNWhisperLocalTokenizer.load(from: prepared.appendingPathComponent("tokenizer"))
        try validate(model: model, at: prepared, hashes: false, cancellation: cancellation)
        try cancellation.check()
        try ensureContained(destination, under: root)
        // Existing valid installs are never silently replaced; the UI offers Remove first.
        if FileManager.default.fileExists(atPath: destination.path) {
            try validate(model: model, at: destination, hashes: true, cancellation: cancellation)
        } else {
            try FileManager.default.moveItem(at: prepared, to: destination)
            var excluded = destination
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        }
        progress(1)
        #else
        throw NNWhisperError.runtimeUnavailable
        #endif
    }

    func remove(model: NNWhisperModelID) async throws {
        #if canImport(WhisperKit)
        let root = try checkedRoot(create: false)
        let folder = modelFolder(model, root: root)
        try ensureContained(folder, under: root)
        if loadedModel == model { await unload() }
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        #else
        throw NNWhisperError.runtimeUnavailable
        #endif
    }

    func unload() async {
        #if canImport(WhisperKit)
        await engine?.unloadModels(); engine = nil; loadedModel = nil
        #endif
    }

    func transcribe(url: URL, model: NNWhisperModelID, language: String,
                    cancellation: NNWhisperCancellation,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> [NNTranscriptSegment] {
        #if canImport(WhisperKit)
        do {
            try cancellation.check()
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { throw NNWhisperError.invalidAudio }
            let duration: Double
            do {
                let audio = try AVAudioFile(forReading: url)
                duration = Double(audio.length) / audio.processingFormat.sampleRate
                guard duration.isFinite, duration > 0 else { throw NNWhisperError.invalidAudio }
            } catch { throw NNWhisperError.invalidAudio }
            let root = try checkedRoot(create: false)
            let folder = modelFolder(model, root: root)
            // Recheck even for a warm model: deletion/replacement must not become an implicit download.
            try validate(model: model, at: folder, hashes: loadedModel != model, cancellation: cancellation)
            if loadedModel != model || engine == nil {
                await unload()
                let tokenizer = try await NNWhisperLocalTokenizer.load(from: folder.appendingPathComponent("tokenizer"))
                try cancellation.check()
                let instance = try await WhisperKit(WhisperKitConfig(
                    model: NNWhisperPinnedAssets.spec(model).folder,
                    downloadBase: folder, modelFolder: folder.appendingPathComponent("model").path,
                    tokenizerFolder: folder.appendingPathComponent("tokenizer"),
                    audioInputConfig: AudioInputOptions(audioLoadingMode: .incremental(chunkDurationSeconds: 30, maxBufferedChunks: 1)),
                    verbose: false, prewarm: false, load: false, download: false,
                    useBackgroundDownloadSession: false
                ))
                // Public protocol injection is necessary: the stock tokenizer loader
                // may download on a corrupt/missing tokenizer even when download=false.
                instance.tokenizer = tokenizer
                instance.textDecoder.isModelMultilingual = true
                engine = instance
                try await instance.loadModels()
                guard instance.textDecoder.logitsSize == (model == .largeV3Turbo ? 51866 : 51865) else {
                    throw NNWhisperError.damagedModel
                }
                loadedModel = model
            }
            try cancellation.check()
            guard let engine else { throw NNWhisperError.notInstalled }
            let normalized = language.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").first.map(String.init) ?? ""
            let decodingLanguage: String? = normalized == "auto" ? nil : normalized
            if let decodingLanguage {
                guard Constants.languages.values.contains(decodingLanguage),
                      engine.tokenizer?.convertTokenToId("<|\(decodingLanguage)|>") != nil else {
                    throw NNWhisperError.unsupportedLanguage
                }
            }
            engine.segmentDiscoveryCallback = { segments in
                guard !cancellation.isCancelled else { return }
                if let end = segments.map(\.end).max(), end.isFinite {
                    progress(max(0, min(0.99, Double(end) / duration)))
                }
            }
            defer { engine.segmentDiscoveryCallback = nil }
            let result = try await engine.transcribe(
                audioPath: url.path,
                audioInputOptions: AudioInputOptions(audioLoadingMode: .incremental(chunkDurationSeconds: 30, maxBufferedChunks: 1)),
                decodeOptions: DecodingOptions(
                    task: .transcribe, language: decodingLanguage, temperatureFallbackCount: 2,
                    detectLanguage: decodingLanguage == nil, skipSpecialTokens: true,
                    withoutTimestamps: false, wordTimestamps: false, suppressBlank: true,
                    concurrentWorkerCount: 1, chunkingStrategy: .vad
                ),
                callback: { _ in cancellation.isCancelled ? false : nil }
            )
            try cancellation.check()
            // The incremental loader already offsets chunk times. Do not add offsets again.
            let final = result.flatMap(\.segments).compactMap { segment -> NNTranscriptSegment? in
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let start = Double(segment.start), end = Double(segment.end)
                guard !text.isEmpty, start.isFinite, end.isFinite, end >= start, start <= duration + 1 else { return nil }
                return NNTranscriptSegment(start: max(0, min(duration, start)), end: max(0, min(duration, end)), text: text)
            }.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
            // Exact same-time duplicates are discarded; adjacent repeated words remain valid speech.
            var output: [NNTranscriptSegment] = []
            for segment in final {
                if let last = output.last, last.text == segment.text,
                   abs(last.start - segment.start) < 0.02, abs(last.end - segment.end) < 0.02 { continue }
                output.append(segment)
            }
            return output
        } catch {
            await unload()
            throw error
        }
        #else
        throw NNWhisperError.runtimeUnavailable
        #endif
    }

    #if canImport(WhisperKit)
    private func checkedRoot(create: Bool) throws -> URL {
        guard let root else { throw NNWhisperError.missingStorage }
        guard root.isFileURL, root.pathComponents.count > 2,
              root.resolvingSymlinksInPath().standardizedFileURL.path == root.path else { throw NNWhisperError.invalidStorage }
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var excluded = root
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw NNWhisperError.missingStorage
        }
        return root
    }

    private func modelFolder(_ model: NNWhisperModelID, root: URL) -> URL {
        root.appendingPathComponent("whisper-1.1.1-" + model.rawValue, isDirectory: true)
    }

    private func ensureContained(_ child: URL, under parent: URL) throws {
        let parentPath = parent.standardizedFileURL.resolvingSymlinksInPath().path
        let childPath = child.standardizedFileURL.resolvingSymlinksInPath().path
        guard childPath.hasPrefix(parentPath + "/"), childPath != parentPath else { throw NNWhisperError.invalidStorage }
    }

    private func checkedChild(_ relative: String, under parent: URL) throws -> URL {
        guard !relative.hasPrefix("/"), !relative.contains("\\"),
              relative.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw NNWhisperError.invalidStorage
        }
        let url = parent.appendingPathComponent(relative)
        try ensureContained(url, under: parent)
        return url
    }

    private func validate(model: NNWhisperModelID, at folder: URL, hashes: Bool, cancellation: NNWhisperCancellation?) throws {
        try ensureContained(folder, under: checkedRoot(create: false))
        guard FileManager.default.fileExists(atPath: folder.path) else { throw NNWhisperError.notInstalled }
        let receiptURL = try checkedChild("receipt.json", under: folder)
        guard let receiptValues = try? receiptURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              receiptValues.isRegularFile == true, (receiptValues.fileSize ?? 4096) < 4096 else { throw NNWhisperError.damagedModel }
        guard let data = try? Data(contentsOf: receiptURL), data.count < 4096,
              let receipt = try? JSONDecoder().decode(NNWhisperReceipt.self, from: data),
              receipt.model == model, receipt.sourceRevision == NNWhisperPinnedAssets.revision,
              receipt.tokenizerRevision == NNWhisperPinnedAssets.spec(model).tokenizerRevision else { throw NNWhisperError.damagedModel }
        for asset in NNWhisperPinnedAssets.spec(model).files {
            let relative = (asset.kind == .model ? "model/" : "tokenizer/") + asset.path
            try verify(asset, file: checkedChild(relative, under: folder), hashes: hashes, cancellation: cancellation)
        }
    }

    private func verify(_ asset: NNWhisperAsset, file: URL, hashes: Bool, cancellation: NNWhisperCancellation?) throws {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, Int64(values.fileSize ?? -1) == asset.bytes else {
            throw NNWhisperError.damagedModel
        }
        guard hashes else { return }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha256 = SHA256(), gitBlob = Insecure.SHA1()
        if asset.hash.count == 40 { gitBlob.update(data: Data("blob \(asset.bytes)\u{0}".utf8)) }
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            try cancellation?.check()
            if asset.hash.count == 64 { sha256.update(data: data) } else { gitBlob.update(data: data) }
        }
        let digest: String
        if asset.hash.count == 64 { digest = sha256.finalize().map { String(format: "%02x", $0) }.joined() }
        else { digest = gitBlob.finalize().map { String(format: "%02x", $0) }.joined() }
        guard digest == asset.hash else { throw NNWhisperError.damagedModel }
    }
    #endif
}

#if canImport(WhisperKit)
private struct NNWhisperReceipt: Codable {
    let model: NNWhisperModelID
    let sourceRevision: String
    let tokenizerRevision: String
}

/// Local-only implementation of WhisperKit's public tokenizer protocol. The
/// upstream WhisperTokenizerWrapper initializer is internal in 1.1.1, so it cannot
/// be constructed by an app. This adapter uses only the public local-file factory.
private final class NNWhisperLocalTokenizer: WhisperTokenizer {
    private let tokenizer: TokenizerWrapper
    let specialTokens: SpecialTokens
    let allLanguageTokens: Set<Int>

    static func load(from directory: URL) async throws -> NNWhisperLocalTokenizer {
        // This factory reads configuration JSON from disk only. Explicit options
        // avoid the SDK's process-global cache directory and environment credentials.
        let localContext = HubApiWrapper(downloadBase: directory, hfToken: "", endpoint: "https://huggingface.co", useBackgroundSession: false)
        let underlying = try await AutoTokenizerWrapper.from(modelFolder: directory, hubApi: localContext)
        return try NNWhisperLocalTokenizer(underlying)
    }

    private init(_ tokenizer: TokenizerWrapper) throws {
        func token(_ text: String) throws -> Int {
            guard let value = tokenizer.convertTokenToId(text) else { throw NNWhisperError.damagedModel }
            return value
        }
        let whitespace = tokenizer.encode(text: " ", addSpecialTokens: false)
        guard whitespace.count == 1, let space = whitespace.first else { throw NNWhisperError.damagedModel }
        // The pinned Hugging Face vocabularies name this token "nocaptions";
        // OpenAI decoding code also calls it "nospeech". Do not hard-code its ID:
        // large-v3 has one more language token and shifts the following IDs.
        guard let noSpeech = tokenizer.convertTokenToId("<|nospeech|>") ?? tokenizer.convertTokenToId("<|nocaptions|>") else {
            throw NNWhisperError.damagedModel
        }
        self.tokenizer = tokenizer
        specialTokens = try SpecialTokens(
            endToken: token("<|endoftext|>"), englishToken: token("<|en|>"),
            noSpeechToken: noSpeech, noTimestampsToken: token("<|notimestamps|>"),
            specialTokenBegin: token("<|endoftext|>"), startOfPreviousToken: token("<|startofprev|>"),
            startOfTranscriptToken: token("<|startoftranscript|>"), timeTokenBegin: token("<|0.00|>"),
            transcribeToken: token("<|transcribe|>"), translateToken: token("<|translate|>"), whitespaceToken: space
        )
        allLanguageTokens = Set(Constants.languages.values.compactMap { tokenizer.convertTokenToId("<|\($0)|>") })
    }

    func encode(text: String) -> [Int] { tokenizer.encode(text: text) }
    func decode(tokens: [Int]) -> String { tokenizer.decode(tokens: tokens) }
    func convertTokenToId(_ token: String) -> Int? { tokenizer.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { tokenizer.convertIdToToken(id) }

    // Word timestamps are disabled in this adapter, but implement the complete
    // protocol for tokenizer callers. Accumulate byte tokens until Unicode is whole;
    // then group space-delimited words without splitting French accented characters.
    func splitToWordTokens(tokenIds: [Int]) -> (words: [String], wordTokens: [[Int]]) {
        let text = tokenizer.decode(tokens: tokenIds.filter { $0 < specialTokens.specialTokenBegin })
        let recognizer = NLLanguageRecognizer(); recognizer.processString(text)
        let language = recognizer.dominantLanguage.flatMap { Locale(identifier: $0.rawValue).language.languageCode?.identifier }
        let separatesWithoutSpaces = ["zh", "ja", "th", "lo", "my", "yue"].contains(language ?? "")
        var fragments: [(String, [Int])] = [], pending: [Int] = []
        for id in tokenIds {
            pending.append(id)
            let decoded = tokenizer.decode(tokens: pending)
            if !decoded.contains("\u{fffd}") || id >= specialTokens.specialTokenBegin {
                fragments.append((decoded, pending)); pending = []
            }
        }
        if !pending.isEmpty { fragments.append((tokenizer.decode(tokens: pending), pending)) }
        var words: [String] = [], tokens: [[Int]] = []
        for (fragment, ids) in fragments {
            let punctuation = !fragment.isEmpty && fragment.trimmingCharacters(in: .whitespaces).unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
            if separatesWithoutSpaces || words.isEmpty || fragment.hasPrefix(" ") || punctuation || (ids.first ?? 0) >= specialTokens.specialTokenBegin {
                words.append(fragment); tokens.append(ids)
            } else {
                words[words.count - 1] += fragment; tokens[tokens.count - 1] += ids
            }
        }
        return (words, tokens)
    }
}

private struct NNWhisperAsset: Sendable {
    enum Kind: Sendable { case model, tokenizer }
    let kind: Kind
    let path: String
    let bytes: Int64
    /// 64 characters: LFS SHA-256; 40 characters: pinned Git blob SHA-1 (including blob header).
    let hash: String
}
private struct NNWhisperModelSpec: Sendable {
    let folder: String
    let tokenizerRepository: String
    let tokenizerRevision: String
    let files: [NNWhisperAsset]
}
private enum NNWhisperPinnedAssets {
    static let repository = "argmaxinc/whisperkit-coreml"
    static let revision = "0f63a7800b00dd0226abd051b906c246e1907482"
    static func spec(_ model: NNWhisperModelID) -> NNWhisperModelSpec {
        switch model {
        case .base:
            return NNWhisperModelSpec(folder: "openai_whisper-base", tokenizerRepository: "openai/whisper-base",
                                      tokenizerRevision: "e37978b90ca9030d5170a5c07aadb050351a65bb", files: [
                .init(kind: .model, path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "c4e096b2abd561f00b9b698401df3fbe1a0d0c8d2476ff19cb4e1995680e827e"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 347, hash: "e316980638e2099e83cb1a93b903717dc12b3c2168d0ab69113764c3767696ba"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/metadata.json", bytes: 1863, hash: "1b82ac5a57544279ce9f5c82c78f6fa5891520cc"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/model.mil", bytes: 579125, hash: "31b155b9b8384df140e6f7080248842f9aea1c90"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/model.mlmodel", bytes: 79853, hash: "1d42038f84b508da5ce9b953302387ffedc097c346d36a56b765109002b6080e"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 41189632, hash: "061ff4d74e5de3937b31288465d6c6f2697f92d121c80b23f51dd26bbdfe642b"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 328, hash: "dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1848, hash: "2d1d4a4a0390fd84f87e4780bd5c76c066220991"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/model.mil", bytes: 10176, hash: "a63d7fa99d6d86db1b76a1f53640cb4aa25e0210"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 354080, hash: "35d74417ef9c765e70f4ef85fe7405015a7086e9af05e3b63a5c2c7c748b2efc"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "6ac1227740ecc2fd7a03df50ac6e2a7f7946acfa77069cf2c486ae0255356b95"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/coremldata.bin", bytes: 633, hash: "9f1f6fe409486e2797d3f0c65d9a6d5af596771760548cd86f41939c54cdbe7c"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/metadata.json", bytes: 4753, hash: "e9546ab1be12f588ceb4b521e85e6f5c406aa743"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/model.mil", bytes: 205217, hash: "bdf5741552d15c82459d7e398927f7972a4fe195"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/model.mlmodel", bytes: 164481, hash: "ae260ff7b95d0c957c3c1f4df4dbeaa0ae6c76bacc55eb86caca8f6820d346f0"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 104122162, hash: "72325d42a4a4ccc8a6fa974ede6cdf2e0770685a5c4f9da94f41495b94d8d174"),
                .init(kind: .model, path: "config.json", bytes: 1464, hash: "61e1ae6f9129c8c6fda294e069baf047f7366e1b"),
                .init(kind: .model, path: "generation_config.json", bytes: 2762, hash: "ce587327c4acabdbbb31865d28a3d79696608181"),
                .init(kind: .tokenizer, path: "config.json", bytes: 1983, hash: "708cca09e7e8a9364e444efe8b4f9c2691fc5f51"),
                .init(kind: .tokenizer, path: "tokenizer.json", bytes: 2480466, hash: "1e95340ff836fad1b5932e800fb7b8c5e6d78a74"),
                .init(kind: .tokenizer, path: "tokenizer_config.json", bytes: 282683, hash: "d13b786c04765fb1a06492b53587752cd67665ea"),
            ])
        case .small:
            return NNWhisperModelSpec(folder: "openai_whisper-small", tokenizerRepository: "openai/whisper-small",
                                      tokenizerRevision: "973afd24965f72e36ca33b3055d56a652f456b4d", files: [
                .init(kind: .model, path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "211457b92a0ced67bb8625efe39799a0030c4fc71eb87d7284ea81043caccde7"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 347, hash: "d68f152b6573ac55203a3dc8383730e6ecde685c7d2a88815b89820c88e35371"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/metadata.json", bytes: 1868, hash: "9f06d3ae86653eca79c3b7b8fbde3379d72185ee"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/model.mil", bytes: 1636668, hash: "0dd59f0859f9a655599067124f0583a5263a0be5"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/model.mlmodel", bytes: 155271, hash: "68ca04660b8b050c68ca54c27d97c47e4133bc591422cb7009de8922d56fb8c9"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 176323456, hash: "fe35cef2c9406993a635639b16f373f6debb0215ac115b7bf93fa03c8e10310b"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 328, hash: "dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1848, hash: "022c382ec7041de63c59dd98893c3134d01b23aa"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/model.mil", bytes: 10176, hash: "a63d7fa99d6d86db1b76a1f53640cb4aa25e0210"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 354080, hash: "267017e533b5f542d195fd9a775f2ba649075128283ce8e86c63a2ec20de5b07"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "39c0d6d55353bc61ef8071081bb958dd1ab7b0b7f2a3338a797f1a64211e084c"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/coremldata.bin", bytes: 633, hash: "b2ccd0b8920701386ab9554f7db47b43e55ee07863280ee5d829d5272839adc2"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/metadata.json", bytes: 4757, hash: "6cdc64a42b740095de45e0b4e49e261bea73558a"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/model.mil", bytes: 392094, hash: "dca5e408299638f61530c44b7ed4442b8e3b646b"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/model.mlmodel", bytes: 313629, hash: "7ea861c6dfdd866ed0f2e7fe0c3df7459daa44481cb25236e03698dd6d259391"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 307287346, hash: "bfea8044a8f38e8d33f56585b1e75ce023d3845e2a945e20480bd7e16558016e"),
                .init(kind: .model, path: "config.json", bytes: 1456, hash: "9dee569cf0c20925208ec84fecbb95e873f8bf24"),
                .init(kind: .model, path: "generation_config.json", bytes: 2779, hash: "cdd26273f9cd1ab8ecda49f5b8c033134c61cb4a"),
                .init(kind: .tokenizer, path: "config.json", bytes: 1967, hash: "113bb3efe3a7396f2ea629eef12637bd8085238d"),
                .init(kind: .tokenizer, path: "tokenizer.json", bytes: 2480466, hash: "1e95340ff836fad1b5932e800fb7b8c5e6d78a74"),
                .init(kind: .tokenizer, path: "tokenizer_config.json", bytes: 282683, hash: "d13b786c04765fb1a06492b53587752cd67665ea"),
            ])
        case .largeV3Turbo:
            return NNWhisperModelSpec(folder: "openai_whisper-large-v3-v20240930_626MB", tokenizerRepository: "openai/whisper-large-v3",
                                      tokenizerRevision: "06f233fe06e710322aca913c1bc4249a0d71fce1", files: [
                .init(kind: .model, path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "56793886ab1adb9ca8a4e335efbe8af6640f40d958ab2d29c3ad2d7d6f712e95"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 348, hash: "ffa9eb76e8e9d9be75a4d527e5249e61d67fd43081c5aa110fd24efa6c8c5ea3"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/metadata.json", bytes: 1922, hash: "7ecaaec9b1af60d12a5b4701f6a14ba2396ace53"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/model.mil", bytes: 934263, hash: "0201c413869fdb60610817722f392dc064986105"),
                .init(kind: .model, path: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 421968768, hash: "e4740fa28ed65907af754af893dfce98473fafb84dd8d718ad346985fe7678c1"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "c5be419f8622083ac7046306400643539f0e7577c843448c36defc090d41e7ce"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 329, hash: "2bfc12cffc2e45e039c7a18f384f09adffb72c182fcd93f9413d405d1a6c1130"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1850, hash: "fa0c2e5993006c311ba50d307cf563ae10a16b5f"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/model.mil", bytes: 10143, hash: "16b67b0978ac178a7540e8520915d2473d4bae03"),
                .init(kind: .model, path: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 373376, hash: "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, hash: "3913b8c9716b284a917cf3744f4d415f2a05e2b910594a14c6cc10092284d3f8"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/coremldata.bin", bytes: 633, hash: "3faabaf66930e66956d8291d0ff485fb382496e30a91a7185548b9b898ce90a9"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/metadata.json", bytes: 4924, hash: "457b227f0ab00cd435c8dfbceb229af8559796af"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/model.mil", bytes: 217177, hash: "1f1a12d6391f6d2d4e98ebaedc88da513460296c"),
                .init(kind: .model, path: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 203199860, hash: "d69700903d518ada33170ab77faaaf464496fb9ff65752c6d5a6109aa2fb02db"),
                .init(kind: .model, path: "config.json", bytes: 1149, hash: "f6c3db01a3124f90b3bfbf3d58e47ba5de1f5ccd"),
                .init(kind: .model, path: "generation_config.json", bytes: 2767, hash: "a023f6f947b0fc4ab7a2986a1c23b014836ec720"),
                .init(kind: .tokenizer, path: "config.json", bytes: 1272, hash: "14c6c8cf48b64ebb1cb8b637e2b0fab3a9774972"),
                .init(kind: .tokenizer, path: "tokenizer.json", bytes: 2480617, hash: "3a5e2ba63acdcac9a19ba56cf9bd27f185bfff61"),
                .init(kind: .tokenizer, path: "tokenizer_config.json", bytes: 282843, hash: "06ffdc8308eae6bb7bd1fdd81e94b0a881a539ab"),
            ])
        }
    }
}
#endif


// MARK: - SOURCE: NNAppleSpeech.swift

// Optional, on-device Apple speech backend. The host owns microphone capture,
// recording persistence, permissions and model-download consent.
import Foundation
import AVFoundation
import Speech
import CoreMedia

struct NNAppleSpeechAvailability: Sendable {
    var supported: Bool
    var installed: Bool
    var usesLegacyAuthorization: Bool
    var reasonKey: String?
}

enum NNAppleSpeechError: Error, LocalizedError, Sendable {
    case unavailable, assetsMissing, authorizationRequired, missingPrivacyDescription, invalidAudio
    case audioQueueFull, finalizationTimedOut, recognizerStopped, notRunning

    var messageKey: String {
        switch self {
        case .unavailable: return "On-device transcription is unavailable for this language on this device."
        case .assetsMissing: return "Download this language before starting live transcription."
        case .authorizationRequired: return "Allow speech recognition before starting live transcription."
        case .missingPrivacyDescription: return "This build needs a speech recognition privacy description. Recording is still available."
        case .invalidAudio: return "This audio format could not be transcribed."
        case .audioQueueFull: return "Live transcription fell behind. Your recording continues."
        case .finalizationTimedOut: return "Transcription did not finish in time. Your recording is retained."
        case .recognizerStopped: return "Live transcription stopped. Your recording continues."
        case .notRunning: return "Live transcription is not running."
        }
    }

    var errorDescription: String? {
        NSLocalizedString(messageKey, tableName: "NeoApps", bundle: .main, comment: "")
    }
}

/// `onUpdate` receives a complete snapshot. Its Boolean is true when the
/// snapshot contains only committed text; false means it has a tentative tail.
/// Finishing the audio archive is the caller's independent responsibility.
@MainActor final class NNAppleSpeechService {
    nonisolated private let ingress = NNApplePCMIngress()
    private var session: (any NNAppleSpeechSession)?
    private var generation = UUID()

    static func availability(language: String) async -> NNAppleSpeechAvailability {
        #if NEO_SPEECH_ANALYZER_SDK
        if #available(iOS 26.0, *) {
            if let module = await NNModernAppleSpeechSession.module(language: language) {
                let installed = await AssetInventory.status(forModules: [module.module]) == .installed
                return .init(supported: true, installed: installed,
                             usesLegacyAuthorization: false,
                             reasonKey: installed ? nil : NNAppleSpeechError.assetsMissing.messageKey)
            }
        }
        #endif
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            return .init(supported: false, installed: false, usesLegacyAuthorization: true,
                         reasonKey: NNAppleSpeechError.unavailable.messageKey)
        }
        // The legacy API exposes offline capability, not an asset inventory.
        // Start still fails closed if its system-managed local model cannot run.
        return .init(supported: true, installed: true, usesLegacyAuthorization: true, reasonKey: nil)
    }

    /// Call only after the host has obtained explicit model-download consent.
    /// Availability checks and `start` never call this method automatically.
    func installAssets(language: String) async throws {
        #if NEO_SPEECH_ANALYZER_SDK
        if #available(iOS 26.0, *),
           let module = await NNModernAppleSpeechSession.module(language: language) {
            try Task.checkCancellation()
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module.module]) {
                try await NNAppleInstallationWaiter(request: request).wait()
            }
            try Task.checkCancellation()
            return
        }
        #endif
        let status = await Self.availability(language: language)
        guard status.supported && status.installed else { throw NNAppleSpeechError.unavailable }
    }

    func start(language: String,
               onUpdate: @escaping @MainActor ([NNTranscriptSegment], Bool) -> Void,
               onError: @escaping @MainActor (Error) -> Void) async throws {
        cancel()
        let token = generation
        let status = await Self.availability(language: language)
        guard generation == token else { throw CancellationError() }
        guard status.supported else { throw NNAppleSpeechError.unavailable }
        guard status.installed else { throw NNAppleSpeechError.assetsMissing }
        if status.usesLegacyAuthorization {
            // The host requests authorization through its own consent broker.
            // This service never creates a surprise system permission prompt.
            guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
                throw NNAppleSpeechError.authorizationRequired
            }
        }

        let channel = NNApplePCMChannel()
        let update: @MainActor ([NNTranscriptSegment], Bool) -> Void = { [weak self] segments, final in
            guard self?.generation == token else { return }
            onUpdate(segments, final)
        }
        let failure: @MainActor (Error) -> Void = { [weak self] error in
            guard let self, self.generation == token else { return }
            self.ingress.finish(throwing: error)
            onError(error)
        }
        let candidate: any NNAppleSpeechSession
        #if NEO_SPEECH_ANALYZER_SDK
        if #available(iOS 26.0, *), !status.usesLegacyAuthorization,
           let module = await NNModernAppleSpeechSession.module(language: language) {
            candidate = NNModernAppleSpeechSession(module: module, channel: channel,
                                                   update: update, failure: failure)
        } else {
            candidate = NNLegacyAppleSpeechSession(language: language, channel: channel,
                                                   update: update, failure: failure)
        }
        #else
        candidate = NNLegacyAppleSpeechSession(language: language, channel: channel,
                                               update: update, failure: failure)
        #endif
        guard generation == token else { candidate.cancel(); throw CancellationError() }
        session = candidate
        do {
            try await candidate.start()
            guard generation == token else { candidate.cancel(); throw CancellationError() }
            ingress.attach(channel)
        } catch {
            candidate.cancel()
            if generation == token { session = nil }
            throw error
        }
    }

    /// May be called from the recorder's serial writer queue. The source buffer
    /// is copied before this method returns; subsequent capture-buffer reuse is
    /// safe. Never call this allocation/copy path on the real-time render thread.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) { ingress.append(buffer) }

    func finish() async throws -> [NNTranscriptSegment] {
        guard let current = session else { throw NNAppleSpeechError.notRunning }
        let token = generation
        ingress.finish()
        let result = try await current.finish()
        guard generation == token else { throw CancellationError() }
        session = nil
        return result
    }

    /// Revokes new input synchronously. Apple analyzer cancellation itself is an
    /// async API; no capture is owned by this service, so the host can stop its
    /// microphone immediately without waiting for transcription cleanup.
    func cancel() {
        generation = UUID()
        ingress.finish(throwing: CancellationError())
        session?.cancel()
        session = nil
    }
}

@MainActor private protocol NNAppleSpeechSession: AnyObject {
    func start() async throws
    func finish() async throws -> [NNTranscriptSegment]
    func cancel()
}

// MARK: Bounded, immutable handoff from the audio writer

private final class NNApplePCMIngress: @unchecked Sendable {
    private let lock = NSLock()
    private var channel: NNApplePCMChannel?
    func attach(_ value: NNApplePCMChannel) {
        lock.lock(); channel = value; lock.unlock()
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let current = channel; lock.unlock()
        current?.append(buffer)
    }
    func finish(throwing error: Error? = nil) {
        lock.lock(); let current = channel; channel = nil; lock.unlock()
        current?.finish(throwing: error)
    }
}

/// Immutable after construction; the queue owns the only mutable PCM copy.
private final class NNApplePCM: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    let duration: Double
    let byteCount: Int
    init(copying source: AVAudioPCMBuffer) throws {
        guard source.frameLength > 0, source.frameLength <= 192_000,
              source.format.sampleRate.isFinite, source.format.sampleRate >= 8_000,
              source.format.sampleRate <= 192_000,
              source.format.channelCount > 0, source.format.channelCount <= 8 else {
            throw NNAppleSpeechError.invalidAudio
        }
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source.audioBufferList))
        guard from.count <= 8,
              from.reduce(0, { $0 + Int($1.mDataByteSize) }) <= 1_024 * 1_024,
              Double(source.frameLength) / source.format.sampleRate <= 1,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            throw NNAppleSpeechError.invalidAudio
        }
        copy.frameLength = source.frameLength
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard from.count == to.count else { throw NNAppleSpeechError.invalidAudio }
        var bytes = 0
        for index in from.indices {
            let count = Int(from[index].mDataByteSize)
            guard count <= Int(to[index].mDataByteSize),
                  let input = from[index].mData, let output = to[index].mData else {
                throw NNAppleSpeechError.invalidAudio
            }
            memcpy(output, input, count)
            bytes += count
        }
        buffer = copy
        byteCount = bytes
        duration = Double(copy.frameLength) / copy.format.sampleRate
    }
}

private final class NNApplePCMChannel: @unchecked Sendable {
    let stream: AsyncThrowingStream<NNApplePCM, Error>
    private let continuation: AsyncThrowingStream<NNApplePCM, Error>.Continuation
    private let lock = NSLock()
    private var closed = false
    private var queuedSeconds = 0.0
    private var queuedBytes = 0

    init() {
        let pair = AsyncThrowingStream<NNApplePCM, Error>.makeStream(bufferingPolicy: .bufferingOldest(1_024))
        stream = pair.stream; continuation = pair.continuation
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if buffer.frameLength == 0 { return }
        do {
            let packet = try NNApplePCM(copying: buffer)
            lock.lock()
            guard !closed else { lock.unlock(); return }
            // Legacy windows may need a few seconds to finalize. Both bounds
            // apply, independently of capture sample rate and channel count.
            guard queuedSeconds + packet.duration <= 16,
                  queuedBytes + packet.byteCount <= 8 * 1_024 * 1_024 else {
                closed = true; lock.unlock()
                continuation.finish(throwing: NNAppleSpeechError.audioQueueFull)
                return
            }
            queuedSeconds += packet.duration; queuedBytes += packet.byteCount
            lock.unlock()
            switch continuation.yield(packet) {
            case .enqueued: break
            case .dropped:
                consumed(packet)
                finish(throwing: NNAppleSpeechError.audioQueueFull)
            case .terminated: consumed(packet)
            @unknown default: finish(throwing: NNAppleSpeechError.audioQueueFull)
            }
        } catch { finish(throwing: error) }
    }

    func consumed(_ packet: NNApplePCM) {
        lock.lock()
        queuedSeconds = max(0, queuedSeconds - packet.duration)
        queuedBytes = max(0, queuedBytes - packet.byteCount)
        lock.unlock()
    }
    func finish(throwing error: Error? = nil) {
        lock.lock(); let wasClosed = closed; closed = true; lock.unlock()
        guard !wasClosed else { return }
        continuation.finish(throwing: error)
    }
}

// MARK: Legacy local recognizer, rolled in bounded windows

/// Each request is restricted to local recognition before being submitted.
/// End-of-request latency is bounded; a timeout ends live text, not recording.
private final class NNLegacySpeechWindow: @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private var completion: CheckedContinuation<[NNTranscriptSegment], Error>?
    private var terminal: Result<[NNTranscriptSegment], Error>?
    private var timeoutTask: Task<Void, Never>?
    private var ending = false
    private var partialSequence = 0
    private let offset: Double
    private let partial: @Sendable (Int, [NNTranscriptSegment]) -> Void

    init(language: String, offset: Double,
         partial: @escaping @Sendable (Int, [NNTranscriptSegment]) -> Void) throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw NNAppleSpeechError.authorizationRequired
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw NNAppleSpeechError.unavailable
        }
        self.recognizer = recognizer; self.offset = offset; self.partial = partial
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
    }

    func start() {
        let created = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let segments = result.bestTranscription.segments.compactMap { part -> NNTranscriptSegment? in
                    let start = self.offset + part.timestamp
                    let end = start + part.duration
                    guard start.isFinite, end.isFinite, start >= 0, end >= start,
                          !part.substring.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                    return NNTranscriptSegment(id: UUID(), start: start, end: end, text: part.substring)
                }
                if result.isFinal { self.complete(.success(segments)) }
                else {
                    self.lock.lock()
                    let alive = self.terminal == nil
                    self.partialSequence += 1; let sequence = self.partialSequence
                    self.lock.unlock()
                    if alive { self.partial(sequence, segments) }
                }
            }
            if let error { self.complete(.failure(error)) }
        }
        lock.lock(); task = created; let cancelled = terminal != nil; lock.unlock()
        if cancelled { created.cancel() }
    }

    var isTerminal: Bool { lock.lock(); defer { lock.unlock() }; return terminal != nil }

    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        lock.lock(); let accepts = terminal == nil && !ending; lock.unlock()
        guard accepts else { return false }
        request.append(buffer)
        return true
    }

    func finish() async throws -> [NNTranscriptSegment] {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let terminal {
                    lock.unlock(); continuation.resume(with: terminal); return
                }
                guard completion == nil else {
                    lock.unlock(); continuation.resume(throwing: NNAppleSpeechError.recognizerStopped); return
                }
                completion = continuation; ending = true
                let timer = Task.detached { [weak self] in
                    do { try await Task.sleep(nanoseconds: 10_000_000_000) }
                    catch { return }
                    self?.complete(.failure(NNAppleSpeechError.finalizationTimedOut))
                    self?.cancelTask()
                }
                timeoutTask = timer
                lock.unlock()
                request.endAudio()
            }
        }, onCancel: { self.cancel() })
    }

    func cancel() { complete(.failure(CancellationError())); cancelTask() }

    private func cancelTask() {
        lock.lock(); let current = task; lock.unlock()
        request.endAudio(); current?.cancel()
    }
    private func complete(_ result: Result<[NNTranscriptSegment], Error>) {
        lock.lock()
        guard terminal == nil else { lock.unlock(); return }
        terminal = result
        let waiter = completion; completion = nil
        let timer = timeoutTask; timeoutTask = nil
        lock.unlock()
        timer?.cancel(); waiter?.resume(with: result)
    }
}

private final class NNLegacyWindowSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var window: NNLegacySpeechWindow?
    private var revoked = false
    func set(_ value: NNLegacySpeechWindow) throws {
        lock.lock(); let denied = revoked; if !denied { window = value }; lock.unlock()
        if denied { value.cancel(); throw CancellationError() }
    }
    func cancel() {
        lock.lock(); revoked = true; let current = window; window = nil; lock.unlock()
        current?.cancel()
    }
}

@MainActor private final class NNLegacyAppleSpeechSession: NNAppleSpeechSession {
    private let language: String
    private let channel: NNApplePCMChannel
    private let update: @MainActor ([NNTranscriptSegment], Bool) -> Void
    private let failure: @MainActor (Error) -> Void
    private let slot = NNLegacyWindowSlot()
    private var producer: Task<Void, Error>?
    private var active = true
    private var committed: [NNTranscriptSegment] = []
    private var finalizedWindow = -1
    private var previewWindow = -1
    private var previewSequence = -1

    init(language: String, channel: NNApplePCMChannel,
         update: @escaping @MainActor ([NNTranscriptSegment], Bool) -> Void,
         failure: @escaping @MainActor (Error) -> Void) {
        self.language = language; self.channel = channel
        self.update = update; self.failure = failure
    }

    func start() async throws {
        let emit: @MainActor @Sendable (Int, Int, [NNTranscriptSegment], Bool) -> Void = { [weak self] index, sequence, text, final in
            self?.receive(window: index, sequence: sequence, segments: text, final: final)
        }
        let first = try Self.window(language: language, offset: 0, index: 0, emit: emit)
        try slot.set(first); first.start()
        let language = language, channel = channel, slot = slot
        producer = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                var window = first
                var index = 0
                var elapsed = 0.0
                var windowDuration = 0.0
                var tail: [NNApplePCM] = []
                var tailDuration = 0.0
                for try await packet in channel.stream {
                    channel.consumed(packet)
                    try Task.checkCancellation()
                    // A recognizer can finalize spontaneously between the
                    // terminal check and append. Retry the same retained packet
                    // in a fresh window rather than dropping that audio.
                    let alreadyAppended = windowDuration < 45 && !window.isTerminal && window.append(packet.buffer)
                    if !alreadyAppended {
                        let text = try await window.finish()
                        await emit(index, .max, text, true)
                        index += 1
                        window = try Self.window(language: language, offset: max(0, elapsed - tailDuration),
                                                 index: index, emit: emit)
                        try slot.set(window); window.start()
                        windowDuration = 0
                        // Brief overlapping audio preserves context across the
                        // recognizer's request boundary. Timestamp/text merging
                        // suppresses repeats when the next window is committed.
                        for previous in tail {
                            guard window.append(previous.buffer) else { throw NNAppleSpeechError.recognizerStopped }
                            windowDuration += previous.duration
                        }
                        guard window.append(packet.buffer) else { throw NNAppleSpeechError.recognizerStopped }
                    }
                    elapsed += packet.duration; windowDuration += packet.duration
                    tail.append(packet); tailDuration += packet.duration
                    while tail.count > 1, tailDuration - tail[0].duration >= 0.8 {
                        tailDuration -= tail.removeFirst().duration
                    }
                }
                try Task.checkCancellation()
                if elapsed > 0 { await emit(index, .max, try await window.finish(), true) }
                else { window.cancel() }
            } catch {
                slot.cancel()
                channel.finish(throwing: error)
                if !(error is CancellationError) { await self?.report(error) }
                throw error
            }
        }
    }

    nonisolated private static func window(language: String, offset: Double, index: Int,
                                          emit: @escaping @MainActor @Sendable (Int, Int, [NNTranscriptSegment], Bool) -> Void)
    throws -> NNLegacySpeechWindow {
        try NNLegacySpeechWindow(language: language, offset: offset) { sequence, segments in
            Task { @MainActor in emit(index, sequence, segments, false) }
        }
    }

    private func receive(window: Int, sequence: Int, segments: [NNTranscriptSegment], final: Bool) {
        guard active, window > finalizedWindow else { return }
        // Callback-to-MainActor hops can be scheduled out of order. An older
        // preview must not replace a newer hypothesis from the same request.
        if !final {
            guard window > previewWindow || (window == previewWindow && sequence > previewSequence) else { return }
            previewWindow = window; previewSequence = sequence
        }
        let fresh = NNAppleTranscriptMerge.afterCommitted(segments, committed: committed)
        if final {
            committed.append(contentsOf: fresh)
            finalizedWindow = window
            update(committed, true)
        } else { update(committed + fresh, false) }
    }
    private func report(_ error: Error) { if active { failure(error) } }
    func finish() async throws -> [NNTranscriptSegment] {
        guard let producer else { throw NNAppleSpeechError.notRunning }
        try await producer.value
        guard active else { throw CancellationError() }
        update(committed, true)
        return committed
    }
    func cancel() {
        active = false; channel.finish(throwing: CancellationError())
        slot.cancel(); producer?.cancel()
    }
}

/// Conservative merge for overlapping recognizer windows. Committed segments
/// are never removed by a later empty/partial result.
enum NNAppleTranscriptMerge {
    static func afterCommitted(_ incoming: [NNTranscriptSegment], committed: [NNTranscriptSegment]) -> [NNTranscriptSegment] {
        guard let last = committed.last else { return incoming }
        return incoming.filter { candidate in
            guard candidate.end > last.end + 0.015 else { return false }
            let word = normalized(candidate.text)
            return !committed.suffix(12).contains { previous in
                normalized(previous.text) == word &&
                candidate.start < previous.end - 0.03 && candidate.end > previous.start + 0.03
            }
        }
    }
    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
    }
}

// MARK: SpeechAnalyzer (iOS 26+ SDK opt-in)

#if NEO_SPEECH_ANALYZER_SDK
/// Cancellation stops this app's wait immediately even if Apple's shared
/// installer is still completing work. Completion is single-shot, so an old
/// system request can never resume a canceled UI operation a second time.
@available(iOS 26.0, *)
private final class NNAppleInstallationWaiter: @unchecked Sendable {
    private let request: AssetInstallationRequest
    private let lock = NSLock()
    private var waiter: CheckedContinuation<Void, Error>?
    private var outcome: Result<Void, Error>?
    private var task: Task<Void, Never>?
    init(request: AssetInstallationRequest) { self.request = request }

    func wait() async throws {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let outcome { lock.unlock(); continuation.resume(with: outcome); return }
                waiter = continuation
                lock.unlock()
                let request = request
                let worker = Task.detached { [weak self] in
                    do {
                        guard self?.shouldBegin() == true else { return }
                        try Task.checkCancellation()
                        try await request.downloadAndInstall()
                        self?.complete(.success(()))
                    } catch { self?.complete(.failure(error)) }
                }
                lock.lock()
                let completed = outcome != nil
                if !completed { task = worker }
                lock.unlock()
                if completed { worker.cancel() }
            }
        }, onCancel: { self.cancel() })
    }

    private func shouldBegin() -> Bool {
        lock.lock(); defer { lock.unlock() }; return outcome == nil
    }

    private func cancel() {
        lock.lock(); let worker = task; lock.unlock()
        complete(.failure(CancellationError()))
        worker?.cancel()
        // Progress cancellation is cooperative. Apple owns shared assets and
        // may still finish/retry a system installation requested by other apps.
        if request.progress.isCancellable { request.progress.cancel() }
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let continuation = waiter; waiter = nil; task = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}

@available(iOS 26.0, *)
private enum NNModernSpeechModule {
    case transcription(SpeechTranscriber)
    case dictation(DictationTranscriber)
    var module: any SpeechModule {
        switch self { case .transcription(let value): return value; case .dictation(let value): return value }
    }
}

@available(iOS 26.0, *)
@MainActor private final class NNModernAppleSpeechSession: NNAppleSpeechSession {
    private let transcriber: NNModernSpeechModule
    private let channel: NNApplePCMChannel
    private let update: @MainActor ([NNTranscriptSegment], Bool) -> Void
    private let failure: @MainActor (Error) -> Void
    private var analyzer: SpeechAnalyzer?
    private var producer: Task<Void, Error>?
    private var results: Task<Void, Error>?
    private var output: AsyncStream<AnalyzerInput>.Continuation?
    private var active = true
    private var committed: [NNTranscriptSegment] = []
    private var drafts: [NNTranscriptSegment] = []

    static func module(language: String) async -> NNModernSpeechModule? {
        let desired = Locale(identifier: language)
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: desired) {
            return .transcription(SpeechTranscriber(locale: locale, transcriptionOptions: [],
                reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange]))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: desired) {
            let preset = DictationTranscriber.Preset.progressiveLongDictation
            return .dictation(DictationTranscriber(locale: locale, contentHints: preset.contentHints,
                transcriptionOptions: preset.transcriptionOptions, reportingOptions: preset.reportingOptions,
                attributeOptions: preset.attributeOptions.union([.audioTimeRange])))
        }
        return nil
    }

    init(module: NNModernSpeechModule, channel: NNApplePCMChannel,
         update: @escaping @MainActor ([NNTranscriptSegment], Bool) -> Void,
         failure: @escaping @MainActor (Error) -> Void) {
        transcriber = module; self.channel = channel; self.update = update; self.failure = failure
    }

    func start() async throws {
        guard await AssetInventory.status(forModules: [transcriber.module]) == .installed else {
            throw NNAppleSpeechError.assetsMissing
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber.module]) else {
            throw NNAppleSpeechError.assetsMissing
        }
        guard active else { throw CancellationError() }
        let analyzer = SpeechAnalyzer(modules: [transcriber.module])
        self.analyzer = analyzer
        let pair = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(32))
        output = pair.continuation
        let channel = channel
        let reader = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            do {
                switch self.transcriber {
                case .transcription(let module):
                    for try await result in module.results {
                        try Task.checkCancellation()
                        self.receive(text: String(result.text.characters), range: result.range, final: result.isFinal)
                    }
                case .dictation(let module):
                    for try await result in module.results {
                        try Task.checkCancellation()
                        self.receive(text: String(result.text.characters), range: result.range, final: result.isFinal)
                    }
                }
            } catch { channel.finish(throwing: error); throw error }
        }
        results = reader
        try await analyzer.start(inputSequence: pair.stream)
        guard active else { throw CancellationError() }
        let converter = NNApplePCMConverter(target: format)
        let continuation = pair.continuation
        producer = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                for try await packet in channel.stream {
                    channel.consumed(packet)
                    try Task.checkCancellation()
                    for buffer in try converter.convert(packet.buffer) {
                        try Self.yield(buffer, to: continuation)
                    }
                }
                try Task.checkCancellation()
                for buffer in try converter.finish() { try Self.yield(buffer, to: continuation) }
                continuation.finish()
                let timeoutState = NNAppleFinalizationTimeout()
                let timeout = Task.detached {
                    do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                    timeoutState.fire()
                    await analyzer.cancelAndFinishNow()
                }
                defer { timeout.cancel() }
                // An input sequence ending does not by itself finalize results.
                do {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                    try await reader.value
                    if timeoutState.didFire { throw NNAppleSpeechError.finalizationTimedOut }
                } catch {
                    if timeoutState.didFire { throw NNAppleSpeechError.finalizationTimedOut }
                    throw error
                }
            } catch {
                continuation.finish(); reader.cancel()
                await analyzer.cancelAndFinishNow()
                if !(error is CancellationError) { await self?.report(error) }
                throw error
            }
        }
    }

    nonisolated private static func yield(_ buffer: AVAudioPCMBuffer,
        to continuation: AsyncStream<AnalyzerInput>.Continuation) throws {
        guard buffer.frameLength > 0 else { return }
        switch continuation.yield(AnalyzerInput(buffer: buffer)) {
        case .enqueued: return
        case .dropped: throw NNAppleSpeechError.audioQueueFull
        case .terminated: throw CancellationError()
        @unknown default: throw NNAppleSpeechError.audioQueueFull
        }
    }

    private func receive(text: String, range: CMTimeRange, final: Bool) {
        guard active else { return }
        let start = range.start.seconds, end = CMTimeRangeGetEnd(range).seconds
        guard start.isFinite, end.isFinite, start >= 0, end >= start else { return }
        drafts.removeAll { $0.start < end + 0.01 && $0.end > start - 0.01 }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = NNTranscriptSegment(id: UUID(), start: start, end: end, text: text)
            if final {
                // Apple emits finalized phrases in order. Do not replace them
                // with a subsequent volatile result that overlaps their audio.
                if committed.last.map({ item.end > $0.end + 0.001 }) ?? true { committed.append(item) }
            } else if committed.last.map({ item.start >= $0.end - 0.01 }) ?? true { drafts.append(item) }
        }
        drafts.sort { $0.start < $1.start }
        update(committed + drafts, drafts.isEmpty)
    }
    private func report(_ error: Error) { if active { failure(error) } }
    func finish() async throws -> [NNTranscriptSegment] {
        guard let producer else { throw NNAppleSpeechError.notRunning }
        try await producer.value
        guard active else { throw CancellationError() }
        drafts = []; update(committed, true)
        return committed
    }
    func cancel() {
        active = false; channel.finish(throwing: CancellationError())
        output?.finish(); producer?.cancel(); results?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}

private final class NNAppleFinalizationTimeout: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() { lock.lock(); fired = true; lock.unlock() }
    var didFire: Bool { lock.lock(); defer { lock.unlock() }; return fired }
}

/// Accessed by exactly one detached producer task. It performs sample-rate and
/// channel conversion off the main actor and drains the converter at EOF.
private final class NNApplePCMConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    init(target: AVAudioFormat) { self.target = target }

    func convert(_ input: AVAudioPCMBuffer) throws -> [AVAudioPCMBuffer] {
        var buffers: [AVAudioPCMBuffer] = []
        if let sourceFormat, !sourceFormat.isEqual(input.format) { buffers = try finish() }
        if input.format.isEqual(target) { buffers.append(input); return buffers }
        if converter == nil {
            guard let created = AVAudioConverter(from: input.format, to: target) else {
                throw NNAppleSpeechError.invalidAudio
            }
            created.primeMethod = .none
            converter = created; sourceFormat = input.format
        }
        guard let converter else { throw NNAppleSpeechError.invalidAudio }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * target.sampleRate / input.format.sampleRate) + 256)
        var supplied = false
        for _ in 0..<8 {
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
                throw NNAppleSpeechError.invalidAudio
            }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return input
            }
            if let error { throw error }
            if status == .error { throw NNAppleSpeechError.invalidAudio }
            if output.frameLength > 0 { buffers.append(output) }
            if status == .inputRanDry || status == .endOfStream || output.frameLength == 0 { return buffers }
        }
        throw NNAppleSpeechError.invalidAudio
    }

    func finish() throws -> [AVAudioPCMBuffer] {
        guard let current = converter else { sourceFormat = nil; return [] }
        defer { converter = nil; sourceFormat = nil }
        var buffers: [AVAudioPCMBuffer] = []
        for _ in 0..<16 {
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4_096) else {
                throw NNAppleSpeechError.invalidAudio
            }
            var error: NSError?
            let status = current.convert(to: output, error: &error) { _, state in
                state.pointee = .endOfStream; return nil
            }
            if let error { throw error }
            if status == .error { throw NNAppleSpeechError.invalidAudio }
            if output.frameLength > 0 { buffers.append(output) }
            if status == .endOfStream || status == .inputRanDry || output.frameLength == 0 { return buffers }
        }
        throw NNAppleSpeechError.invalidAudio
    }
}
#endif


// MARK: - SOURCE: NNModelStore.swift

// Neo Notes — native, local-first notebook module for OmniVox Neo.
// This file is combined with the other Parts into NeoNotesApp.swift.
// Deployment target: iOS 17. Optional SDK gates are documented in INTEGRATION.md.
import SwiftUI
import UIKit
import PDFKit
import PencilKit
import UniformTypeIdentifiers
import AVFoundation
import Combine

@MainActor func NNL(_ key: String) -> String { NeoAppStrings.text(key) }

enum NNPaper: String, Codable, CaseIterable { case blank, ruled, grid, dots }
enum NNLayout: String, Codable, CaseIterable { case canvas, pages }
enum NNCardKind: String, Codable { case text, math, pdf, image, tape }
enum NNDock: String, Codable, CaseIterable { case automatic, leading, trailing, top }

/// Optional on NNSection so notebooks saved before the paper redesign decode unchanged.
struct NNPaperSettings: Codable, Equatable {
    var spacing: Double = 24
    var pageWidth: Double = 612
    var pageHeight: Double = 792
    var landscape: Bool = false
    var size: CGSize {
        let w = pageWidth.isFinite ? min(2400, max(200, pageWidth)) : 612
        let h = pageHeight.isFinite ? min(2400, max(200, pageHeight)) : 792
        return landscape ? CGSize(width: max(w, h), height: min(w, h))
            : CGSize(width: min(w, h), height: max(w, h))
    }
}

struct NNRect: Codable, Equatable {
    var x: Double; var y: Double; var width: Double; var height: Double
    init(_ r: CGRect) { x = r.minX; y = r.minY; width = r.width; height = r.height }
    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var isValid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite) && abs(x) <= 1e12 && abs(y) <= 1e12
            && width > 0 && height > 0 && width <= 1e12 && height <= 1e12
    }
}

struct NNCard: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: NNCardKind
    var rect: NNRect
    var text = ""
    var asset: String? = nil
    var pdfPage: Int = 0
    var fontSize: Double = 20
    var colorHex = "222538"
    var backgroundHex = "FFFFFF"
    var isBold = false
    var isRevealed = false
    var isLocked = false
    // Automatic math is a derived overlay. Ink remains the authoritative original.
    var automatic = false
    var sourceInkBounds: NNRect? = nil
    var recognizedUsing: String? = nil
    var recognitionConfidence: Float? = nil
    var recordingID: UUID? = nil
    var recordingTime: Double? = nil
}

struct NNBookmark: Codable, Identifiable, Equatable {
    var id = UUID(); var name: String; var viewport: NNViewport
}
struct NNAudioClip: Codable, Identifiable, Equatable {
    var id = UUID(); var asset: String; var created = Date(); var duration: Double
    var transcript: NNClipTranscript? = nil
    var displayName: String? = nil
}
struct NNInkAudioCue: Codable, Identifiable, Equatable {
    var id = UUID(); var clipID: UUID; var seconds: Double; var viewport: NNViewport
}
struct NNSection: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var layout: NNLayout = .canvas
    var paper: NNPaper = .blank
    var paperHex = "FFFEFA"
    var paperSettings: NNPaperSettings? = nil
    var paperSpacing: Double {
        let value = paperSettings?.spacing ?? 24
        return value.isFinite ? min(72, max(8, value)) : 24
    }
    var paperSize: CGSize { (paperSettings ?? NNPaperSettings()).size }
    var pageCount = 1
    var canvasPaperBounds: NNPaperBounds? {
        layout == .pages ? NNPaperBounds(size: paperSize, pageCount: pageCount) : nil
    }
    var ink = NNInkState()
    var cards: [NNCard] = []
    var bookmarks: [NNBookmark] = []
    var clips: [NNAudioClip] = []
    var audioCues: [NNInkAudioCue] = []
    var automaticMath = true
    var angleMode: NNAngleMode = .radians
    var recognizedText = ""
    var recognizedAt: Date? = nil
    // Calculations are scoped to a section. This prevents an unrelated notebook
    // from silently changing a variable with the same name.
}
struct NNNotebook: Codable, Identifiable, Equatable {
    var schema = 1
    var id = UUID()
    var title: String
    var folderID: UUID? = nil
    var tint = "6863D9"
    var created = Date()
    var modified = Date()
    var favorite = false
    var isTrashed = false
    var sections: [NNSection]
    var selectedSection: UUID?
    var assets: [String] = []
}
struct NNNotebookInfo: Codable, Identifiable, Equatable {
    var id: UUID; var title: String; var folderID: UUID?; var tint: String
    var modified: Date; var favorite: Bool; var isTrashed: Bool
    init(_ note: NNNotebook) {
        id = note.id; title = note.title; folderID = note.folderID; tint = note.tint
        modified = note.modified; favorite = note.favorite; isTrashed = note.isTrashed
    }
}
struct NNFolder: Codable, Identifiable, Equatable {
    var id = UUID(); var name: String
    var parentID: UUID? = nil
    var tint: String? = nil
}
struct NNLibrary: Codable {
    var schema = 1
    var notebooks: [NNNotebookInfo] = []
    var folders: [NNFolder] = []
    // IDs of imports already incorporated; never compare filenames as identity.
    var incorporatedImports: [String] = []
}
enum NNPencilSqueezeAction: String, Codable, CaseIterable, Identifiable {
    case eraser, tools, undo, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .eraser: "Eraser / Previous Tool"
        case .tools: "Tools and styles"
        case .undo: "Undo"
        case .none: "Do Nothing"
        }
    }
}
struct NNPreferences: Codable {
    var dock: NNDock = .automatic
    var fingerDrawing = false
    var squeezeAction: NNPencilSqueezeAction = .eraser
    var tool: NNTool = .pen
    var width: Double = 3
    var opacity: Double = 1
    var colorHex = "25283D"
    var ruler = false
    var readOnly = false
    var presets: [String: NNBrushPreset] = [:]
    var cleanupMode: NNInkCleanupMode = .off
    var immersiveCanvas = true
    var transcription = NNTranscriptionPreferences()
    init() { }
    private enum CodingKeys: String, CodingKey {
        case dock, fingerDrawing, squeezeAction, tool, width, opacity, colorHex, ruler, readOnly, presets
        case cleanupMode, immersiveCanvas, transcription
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dock = try c.decodeIfPresent(NNDock.self, forKey: .dock) ?? .automatic
        fingerDrawing = try c.decodeIfPresent(Bool.self, forKey: .fingerDrawing) ?? false
        squeezeAction = try c.decodeIfPresent(NNPencilSqueezeAction.self, forKey: .squeezeAction) ?? .eraser
        tool = try c.decodeIfPresent(NNTool.self, forKey: .tool) ?? .pen
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 3
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "25283D"
        ruler = try c.decodeIfPresent(Bool.self, forKey: .ruler) ?? false
        readOnly = try c.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        presets = try c.decodeIfPresent([String: NNBrushPreset].self, forKey: .presets) ?? [:]
        cleanupMode = try c.decodeIfPresent(NNInkCleanupMode.self, forKey: .cleanupMode) ?? .off
        immersiveCanvas = try c.decodeIfPresent(Bool.self, forKey: .immersiveCanvas) ?? true
        transcription = try c.decodeIfPresent(NNTranscriptionPreferences.self, forKey: .transcription) ?? NNTranscriptionPreferences()
    }
}
struct NNBrushPreset: Codable { var width: Double; var opacity: Double; var colorHex: String }
struct NNPortableNotebook: Codable {
    let format: String
    let version: Int
    var notebook: NNNotebook
    var assets: [String: Data]
}
private enum NNPreparedImport: Sendable { case pdf(Data), text(String, word: Bool) }

import Speech

/// One instance per NeoAppContext launch. Supplied host consent closures remain
/// authoritative. Missing optional speech integrations receive concrete local
/// implementations; microphone capture always calls context.request first.
/// Call the synchronous revocation methods when profile consent is withdrawn,
/// the profile locks, or the host tears down the module.
@MainActor final class NeoNotesRuntime: ObservableObject {
    var microphoneConsentIsCurrent: (() -> Bool)?
    var requestTranscriptionAccess: ((_ requiresSystemAuthorization: Bool) async throws -> Bool)?
    var transcriptionConsentIsCurrent: (() -> Bool)?
    var requestModelDownload: (() async throws -> Bool)?
    var modelDownloadConsentIsCurrent: (() -> Bool)?
    var whisperModelDirectory: (() throws -> URL)?
    /// Optional host file deletion. Without this, the controller atomically
    /// replaces an unreferenced audio payload with empty Data via context.storage.
    var removeStoredAsset: ((_ name: String) throws -> Void)?
    private var fallbackMicrophoneLease = false
    private var fallbackSpeechLease = false
    private var fallbackDownloadLease = false
    private var usesFallbackMicrophone = false
    private var fallbackNeedsSpeechAuthorization = false
    private var speechAuthorizationGeneration = UUID()
    private weak var boundContext: NeoAppContext?
    private var hasBoundContext = false
    @Published private(set) var microphoneRevocation = 0
    private var microphoneStopHandlers: [UUID: () -> Void] = [:]
    private var transcriptionStopHandlers: [UUID: () -> Void] = [:]
    private var modelDownloadStopHandlers: [UUID: () -> Void] = [:]
    func revokeMicrophone() {
        fallbackMicrophoneLease = false
        for stop in Array(microphoneStopHandlers.values) { stop() }
        microphoneRevocation += 1
    }
    func revokeTranscription() {
        fallbackSpeechLease = false; speechAuthorizationGeneration = UUID()
        for stop in Array(transcriptionStopHandlers.values) { stop() }
    }
    func revokeModelDownloads() {
        fallbackDownloadLease = false
        for stop in Array(modelDownloadStopHandlers.values) { stop() }
    }
    func observeMicrophoneRevocation(_ stop: @escaping () -> Void) -> UUID {
        let id = UUID(); microphoneStopHandlers[id] = stop; return id
    }
    func observeTranscriptionRevocation(_ stop: @escaping () -> Void) -> UUID {
        let id = UUID(); transcriptionStopHandlers[id] = stop; return id
    }
    func observeModelDownloadRevocation(_ stop: @escaping () -> Void) -> UUID {
        let id = UUID(); modelDownloadStopHandlers[id] = stop; return id
    }
    func removeMicrophoneObserver(_ id: UUID) { microphoneStopHandlers[id] = nil }
    func removeTranscriptionObserver(_ id: UUID) { transcriptionStopHandlers[id] = nil }
    func removeModelDownloadObserver(_ id: UUID) { modelDownloadStopHandlers[id] = nil }
    init(microphoneConsentIsCurrent: (() -> Bool)? = nil) {
        self.microphoneConsentIsCurrent = microphoneConsentIsCurrent
    }

    static func forContext(_ context: NeoAppContext) -> NeoNotesRuntime {
        let runtime = NeoNotesRuntime()
        runtime.configureDefaults(context: context)
        return runtime
    }

    /// Called by the audio controller after the real Neo permission request.
    /// A host-provided query is never replaced by this per-launch grant lease.
    func didRequestMicrophone(granted: Bool) {
        if usesFallbackMicrophone { fallbackMicrophoneLease = granted }
    }

    /// A runtime is never rebound to another profile's context. In particular,
    /// an old model-directory closure must not be used after a host reuses it.
    @discardableResult func configureDefaults(context: NeoAppContext) -> Bool {
        if hasBoundContext && boundContext !== context {
            revokeMicrophone(); revokeTranscription(); revokeModelDownloads()
            return false
        }
        boundContext = context; hasBoundContext = true
        if microphoneConsentIsCurrent == nil {
            usesFallbackMicrophone = true
            microphoneConsentIsCurrent = { [weak self, weak context] in
                context != nil && self?.fallbackMicrophoneLease == true
                    && AVAudioApplication.shared.recordPermission == .granted
            }
        }
        if requestTranscriptionAccess == nil && transcriptionConsentIsCurrent == nil {
            requestTranscriptionAccess = { [weak self, weak context] requiresSystemAuthorization in
                guard let self, context != nil, !Task.isCancelled else { return false }
                let token = self.speechAuthorizationGeneration
                var allowed = true
                if requiresSystemAuthorization {
                    guard let purpose = Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String,
                          !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw NNAppleSpeechError.missingPrivacyDescription
                    }
                    allowed = await withCheckedContinuation { continuation in
                        SFSpeechRecognizer.requestAuthorization { status in
                            continuation.resume(returning: status == .authorized)
                        }
                    }
                }
                guard token == self.speechAuthorizationGeneration, context != nil, !Task.isCancelled else { return false }
                self.fallbackNeedsSpeechAuthorization = requiresSystemAuthorization
                self.fallbackSpeechLease = allowed
                return allowed
            }
            transcriptionConsentIsCurrent = { [weak self, weak context] in
                guard let self, context != nil else { return false }
                return self.fallbackSpeechLease && (!self.fallbackNeedsSpeechAuthorization
                    || SFSpeechRecognizer.authorizationStatus() == .authorized)
            }
        }
        if requestModelDownload == nil && modelDownloadConsentIsCurrent == nil {
            // Only explicit Download actions call this closure. Creating the
            // app, opening a note, and starting recognition never download data.
            requestModelDownload = { [weak self, weak context] in
                guard let self, context != nil, !Task.isCancelled else { return false }
                self.fallbackDownloadLease = true
                return true
            }
            modelDownloadConsentIsCurrent = { [weak self, weak context] in
                context != nil && self?.fallbackDownloadLease == true
            }
        }
        if whisperModelDirectory == nil {
            whisperModelDirectory = { [weak context] in
                guard let context else { throw NNWhisperError.missingStorage }
                let namespace = try NNSpeechStorageNamespace.resolve(
                    read: { try context.storage.readData(named: "neo-notes-speech-namespace.txt") },
                    write: { try context.storage.writeData($0, named: "neo-notes-speech-namespace.txt") })
                let base = try FileManager.default.url(for: .applicationSupportDirectory,
                    in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("NeoNotesSpeechModels", isDirectory: true)
                let directory = base.appendingPathComponent(namespace.uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete])
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
                var protected = directory
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try protected.setResourceValues(values)
                return directory
            }
        }
        return true
    }

    /// Call after capture/inference have stopped during account deletion if the
    /// host uses the built-in model-directory adapter. Models contain no audio.
    func removeFallbackSpeechModels(context: NeoAppContext) throws {
        guard let data = try context.storage.readData(named: "neo-notes-speech-namespace.txt"),
              data.count <= 64, let text = String(data: data, encoding: .utf8),
              let namespace = UUID(uuidString: text) else { return }
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("NeoNotesSpeechModels", isDirectory: true)
        let directory = base.appendingPathComponent(namespace.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}

@MainActor final class NNStore: ObservableObject {
    let context: NeoAppContext
    @Published var library = NNLibrary()
    @Published var notebook: NNNotebook?
    @Published var preferences = NNPreferences()
    @Published var error: String?
    @Published var notice: String?
    @Published var saving = false
    @Published var hasUnsavedChanges = false
    @Published var storageAvailable = false
    @Published var busy = false
    @Published var undoAvailable = false
    @Published var redoAvailable = false
    private var undoNotes: [NNNotebook] = []
    private var redoNotes: [NNNotebook] = []
    private var saveTask: Task<Void, Never>?
    private var coalescedSnapshot: NNNotebook?
    private var loadingImports = false
    private var active = false
    private var preparationTask: Task<NNPreparedImport, Error>?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(context: NeoAppContext) {
        self.context = context
        preferences.fingerDrawing = UIDevice.current.userInterfaceIdiom == .phone
    }
    lazy var assetCache = NNAssetCache(store: self)
    lazy var libraryPreviews = NNLibraryPreviewCache()
    var section: NNSection? {
        guard let n = notebook else { return nil }
        return n.sections.first { $0.id == n.selectedSection } ?? n.sections.first
    }
    var sectionIndex: Int? {
        guard let id = section?.id else { return nil }
        return notebook?.sections.firstIndex { $0.id == id }
    }
    func start() {
        active = true
        guard !storageAvailable else { return }
        do {
            if let data = try context.storage.readData(named: "neo-notes-library.json") {
                let decoded = try decoder.decode(NNLibrary.self, from: data)
                guard decoded.schema == 1 else { throw NNStoreError.unsupportedVersion }
                library = decoded
            }
            if let data = try context.storage.readData(named: "neo-notes-settings.json") {
                preferences = try decoder.decode(NNPreferences.self, from: data)
                preferences.width = min(30, max(0.5, preferences.width))
                preferences.opacity = min(1, max(0.1, preferences.opacity))
            }
            storageAvailable = true
            reloadImports()
        } catch { fail(error, prefix: "Storage could not be opened. Your existing files were not changed.") }
    }
    func create(title: String? = nil, layout: NNLayout = .pages) {
        guard storageAvailable, flush() else { return }
        let section = NNSection(title: NNL("Section 1"), layout: layout)
        let noteTitle = title ?? NNL("Note") + " " + Date.now.formatted(date: .abbreviated, time: .omitted)
        let note = NNNotebook(title: noteTitle, sections: [section], selectedSection: section.id)
        notebook = note; clearHistory(); hasUnsavedChanges = true
        _ = flush()
    }
    func open(_ id: UUID) {
        guard storageAvailable, flush() else { return }
        do {
            guard let data = try context.storage.readData(named: noteName(id)) else { throw NNStoreError.missingFile }
            var note = try decoder.decode(NNNotebook.self, from: data)
            try validate(note)
            // Older notebooks may already have ink on their last page. Restore
            // the trailing-blank invariant once, without rewriting existing ink.
            var addedPage = false
            for index in note.sections.indices {
                guard let paper = note.sections[index].canvasPaperBounds else { continue }
                let count = paper.pageCountAfterWriting(newInkBounds: note.sections[index].ink.records.map(\.worldBounds))
                if count != note.sections[index].pageCount {
                    note.sections[index].pageCount = count; addedPage = true
                }
            }
            notebook = note; clearHistory(); hasUnsavedChanges = addedPage
            if addedPage { scheduleSave() }
        } catch { fail(error, prefix: "This notebook could not be opened.") }
    }
    func close() { if flush() { notebook = nil; clearHistory() } }
    func selectSection(_ id: UUID) {
        guard notebook?.sections.contains(where: { $0.id == id }) == true else { return }
        edit(recordUndo: false) { $0.selectedSection = id }
    }
    func addSection() {
        var s = NNSection(title: NNL("New section"))
        s.layout = section?.layout ?? .pages
        s.paper = section?.paper ?? .blank
        s.paperHex = section?.paperHex ?? "FFFFFF"
        s.paperSettings = section?.paperSettings
        edit { $0.sections.append(s); $0.selectedSection = s.id }
    }
    func deleteSection(_ id: UUID) {
        guard (notebook?.sections.count ?? 0) > 1 else { return }
        edit { n in
            n.sections.removeAll { $0.id == id }
            if n.selectedSection == id { n.selectedSection = n.sections.first?.id }
        }
    }
    func edit(recordUndo: Bool = true, _ operation: (inout NNNotebook) -> Void) {
        guard storageAvailable, var n = notebook else { return }
        let previous = n
        operation(&n)
        guard n != previous else { return }
        if recordUndo { pushUndo(previous); redoNotes.removeAll() }
        n.modified = Date(); notebook = n; hasUnsavedChanges = true
        refreshHistory(); scheduleSave()
    }
    func editSection(recordUndo: Bool = true, _ operation: (inout NNSection) -> Void) {
        guard let index = sectionIndex else { return }
        edit(recordUndo: recordUndo) { operation(&$0.sections[index]) }
    }
    func replaceInk(_ ink: NNInkState, recording: (UUID, Double)? = nil) {
        guard let old = section?.ink, old != ink else { return }
        let contentChanged = old.records != ink.records
        // A camera gesture changes no ink. Do not build two full stroke maps,
        // invalidate recognition, or retain an undo snapshot on every pan frame.
        if !contentChanged {
            editSection(recordUndo: false) { $0.ink = ink }
            return
        }
        let oldByID = Dictionary(old.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newByID = Dictionary(ink.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let changed = old.records.filter { newByID[$0.id] != $0 }.map(\.worldBounds)
            + ink.records.filter { oldByID[$0.id] != $0 }.map(\.worldBounds)
        let newlyWritten = (preferences.tool.isInk || preferences.tool.isShape)
            ? ink.records.filter { oldByID[$0.id] == nil }.map(\.worldBounds) : []
        editSection(recordUndo: contentChanged) { s in
            s.ink = ink
            if let paper = s.canvasPaperBounds {
                s.pageCount = paper.pageCountAfterWriting(newInkBounds: newlyWritten)
            }
            if contentChanged {
                // Recognition overlays must never survive a changed expression
                // as an apparently valid old answer. Recreate them after OCR.
                s.cards.removeAll { card in
                    guard card.automatic, let rect = card.sourceInkBounds?.cgRect else { return false }
                    // New symbols beside the old line can change its expression.
                    let area = rect.insetBy(dx: -max(rect.height, 8 / old.viewport.scale), dy: -rect.height / 2)
                    return changed.contains { area.intersects($0) }
                }
                s.recognizedText = ""; s.recognizedAt = nil
                if let (clip, seconds) = recording {
                    if s.audioCues.count < 20_000 { s.audioCues.append(NNInkAudioCue(clipID: clip, seconds: seconds, viewport: ink.viewport)) }
                }
            }
        }
    }
    func undo() {
        guard let previous = undoNotes.popLast(), let current = notebook else { return }
        redoNotes.append(current); trimHistory(&redoNotes); notebook = previous; hasUnsavedChanges = true
        refreshHistory(); scheduleSave()
    }
    func redo() {
        guard let next = redoNotes.popLast(), let current = notebook else { return }
        pushUndo(current); notebook = next; hasUnsavedChanges = true
        refreshHistory(); scheduleSave()
    }
    func beginCoalescedEdit() { if coalescedSnapshot == nil { coalescedSnapshot = notebook } }
    func endCoalescedEdit() {
        if let before = coalescedSnapshot, before != notebook {
            pushUndo(before); redoNotes.removeAll(); refreshHistory()
        }
        coalescedSnapshot = nil
    }
    private func pushUndo(_ n: NNNotebook) {
        undoNotes.append(n)
        trimHistory(&undoNotes)
    }
    private func trimHistory(_ history: inout [NNNotebook]) {
        // A count limit alone is insufficient for large freeform notebooks.
        // This deliberately overestimates shared Data/COW buffers for a safe cap.
        let budget = 32 * 1024 * 1024
        func cost(_ note: NNNotebook) -> Int {
            var total = 1024 + note.title.utf8.count + note.tint.utf8.count
            for asset in note.assets { total += asset.utf8.count + 32 }
            for section in note.sections {
                total += 512 + section.title.utf8.count + section.recognizedText.utf8.count
                total += section.audioCues.count * 192
                for bookmark in section.bookmarks { total += 192 + bookmark.name.utf8.count }
                for record in section.ink.records { total += record.data.count + 192 }
                for card in section.cards {
                    total += 512 + card.text.utf8.count
                    total += card.asset?.utf8.count ?? 0
                    total += card.recognizedUsing?.utf8.count ?? 0
                }
                for clip in section.clips {
                    total += 256 + clip.asset.utf8.count + (clip.displayName?.utf8.count ?? 0)
                    if let transcript = clip.transcript {
                        total += transcript.language.utf8.count + transcript.engine.utf8.count
                        total += transcript.model?.utf8.count ?? 0
                        for segment in transcript.segments { total += segment.text.utf8.count + 128 }
                        for segment in transcript.originalSegments ?? [] { total += segment.text.utf8.count + 128 }
                    }
                }
                if total > budget { return budget + 1 }
            }
            return total
        }
        var used = 0
        for note in history { used += cost(note) }
        while !history.isEmpty && (history.count > 24 || used > budget) {
            used -= cost(history.removeFirst())
        }
    }
    func releaseRecreatableMemory() {
        clearHistory(); coalescedSnapshot = nil
        assetCache.clear(); libraryPreviews.clear()
    }
    private func refreshHistory() { undoAvailable = !undoNotes.isEmpty; redoAvailable = !redoNotes.isEmpty }
    private func clearHistory() { undoNotes.removeAll(); redoNotes.removeAll(); refreshHistory() }
    func savePreferences() {
        guard storageAvailable else { return }
        preferences.presets[preferences.tool.rawValue] = NNBrushPreset(width: preferences.width, opacity: preferences.opacity, colorHex: preferences.colorHex)
        do { try context.storage.writeData(encoder.encode(preferences), named: "neo-notes-settings.json") }
        catch { fail(error, prefix: "Settings could not be saved.") }
    }
    func selectTool(_ tool: NNTool) {
        preferences.presets[preferences.tool.rawValue] = NNBrushPreset(width: preferences.width, opacity: preferences.opacity, colorHex: preferences.colorHex)
        preferences.tool = tool
        if let preset = preferences.presets[tool.rawValue] {
            preferences.width = min(30, max(0.5, preset.width))
            preferences.opacity = min(1, max(0.1, preset.opacity)); preferences.colorHex = preset.colorHex
        } else if tool == .marker { preferences.width = 18; preferences.opacity = 0.5; preferences.colorHex = "E0A530" }
        else if tool.isInk { preferences.width = 3; preferences.opacity = 1 }
        savePreferences()
    }
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }; _ = self?.flush()
        }
    }
    @discardableResult func flush() -> Bool {
        saveTask?.cancel(); saveTask = nil
        guard storageAvailable else { return !hasUnsavedChanges }
        guard hasUnsavedChanges, let note = notebook else { return true }
        saving = true; defer { saving = false }
        do {
            // Commit payload before index. Neo's writeData uses atomic replacement.
            // Preserve a last-good copy when available for manual recovery.
            let filename = noteName(note.id)
            if let old = try context.storage.readData(named: filename) {
                try context.storage.writeData(old, named: "backup-" + filename)
            }
            try context.storage.writeData(encoder.encode(note), named: filename)
            let info = NNNotebookInfo(note)
            if let i = library.notebooks.firstIndex(where: { $0.id == note.id }) { library.notebooks[i] = info }
            else { library.notebooks.append(info) }
            try saveLibrary()
            hasUnsavedChanges = false
            return true
        } catch { fail(error, prefix: "Your latest changes could not be saved. Keep this notebook open and try again."); return false }
    }
    func stop() {
        _ = flush(); active = false
        saveTask?.cancel(); saveTask = nil
        preparationTask?.cancel(); preparationTask = nil
    }
    func addFolder(_ name: String, parentID: UUID? = nil) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 100, storageAvailable else { return }
        let old = library
        let parent = library.folders.contains { $0.id == parentID } ? parentID : nil
        library.folders.append(NNFolder(name: value, parentID: parent))
        do { try saveLibrary() } catch { library = old; fail(error) }
    }
    func updateInfo(_ id: UUID, action: (inout NNNotebook) -> Void) {
        open(id)
        guard notebook?.id == id else { return }
        edit(action); _ = flush()
    }
    /// Read a preview without activating a notebook or disturbing its undo history.
    func libraryNotebook(_ id: UUID) throws -> NNNotebook {
        guard storageAvailable, let data = try context.storage.readData(named: noteName(id)),
              data.count <= 100 * 1024 * 1024 else { throw NNStoreError.missingFile }
        let note = try decoder.decode(NNNotebook.self, from: data)
        try validate(note)
        return note
    }
    @discardableResult func updateLibraryNotebook(_ id: UUID, action: (inout NNNotebook) -> Void) -> Bool {
        guard storageAvailable else { return false }
        if notebook?.id == id { edit(action); return flush() }
        do {
            var note = try libraryNotebook(id)
            action(&note); note.modified = Date()
            try context.storage.writeData(encoder.encode(note), named: noteName(id))
            var updated = library
            let info = NNNotebookInfo(note)
            if let index = updated.notebooks.firstIndex(where: { $0.id == id }) { updated.notebooks[index] = info }
            else { updated.notebooks.append(info) }
            try context.storage.writeData(encoder.encode(updated), named: "neo-notes-library.json")
            library = updated
            return true
        } catch { fail(error); return false }
    }
    func renameFolder(_ id: UUID, to name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard storageAvailable, !value.isEmpty, let index = library.folders.firstIndex(where: { $0.id == id }) else { return }
        let previous = library
        library.folders[index].name = String(value.prefix(100))
        do { try saveLibrary() } catch { library = previous; fail(error) }
    }
    func removeFolder(_ id: UUID) {
        guard storageAvailable else { return }
        // Remove just this folder. Children become top-level and notes become
        // unfiled; deleting a folder never deletes the user's notebooks.
        let ids = library.notebooks.filter { $0.folderID == id }.map(\.id)
        for noteID in ids {
            guard updateLibraryNotebook(noteID, action: { $0.folderID = nil }) else { return }
        }
        let previous = library
        library.folders.removeAll { $0.id == id }
        for index in library.folders.indices where library.folders[index].parentID == id {
            library.folders[index].parentID = nil
        }
        do { try saveLibrary() } catch { library = previous; fail(error) }
    }
    // MARK: Audio origin persistence
    // Capture belongs to the notebook where it started, even while another
    // notebook (or the library) is visible. These helpers never open a note.
    func prepareAudioOriginForCapture(_ id: UUID, sectionID: UUID) throws {
        guard notebook?.id == id, flush() else { throw NNStoreError.unsaved }
        _ = try audioOriginNotebook(id, sectionID: sectionID)
        // Undo of "add section" must not remove a live capture's destination.
        // This checkpoint applies only to the note in which capture begins.
        coalescedSnapshot = nil; clearHistory()
    }
    func audioOriginNotebook(_ id: UUID, sectionID: UUID) throws -> NNNotebook {
        guard storageAvailable,
              library.notebooks.contains(where: { $0.id == id && !$0.isTrashed }) else { throw NNStoreError.missingFile }
        let note: NNNotebook
        if let current = notebook, current.id == id { note = current }
        else { note = try libraryNotebook(id) }
        guard note.id == id, !note.isTrashed,
              note.sections.contains(where: { $0.id == sectionID }) else { throw NNStoreError.missingFile }
        return note
    }
    func audioOriginClip(_ id: UUID, notebookID: UUID, sectionID: UUID) throws -> NNAudioClip {
        let note = try audioOriginNotebook(notebookID, sectionID: sectionID)
        guard let clip = note.sections.first(where: { $0.id == sectionID })?.clips.first(where: { $0.id == id }) else {
            throw NNStoreError.missingFile
        }
        return clip
    }
    func saveAudioRecording(_ clip: NNAudioClip, data: Data, notebookID: UUID, sectionID: UUID) throws {
        guard !data.isEmpty, data.count <= 100 * 1024 * 1024,
              Self.validAssetName(clip.asset), clip.asset.hasSuffix(".m4a"),
              clip.duration.isFinite, (0...7201).contains(clip.duration),
              clip.transcript?.isValid != false else { throw NNStoreError.invalidDocument }
        var note = try audioOriginNotebook(notebookID, sectionID: sectionID)
        guard let section = note.sections.firstIndex(where: { $0.id == sectionID }) else { throw NNStoreError.missingFile }
        if let index = note.sections[section].clips.firstIndex(where: { $0.id == clip.id }) {
            // An index write can fail after the notebook payload succeeded.
            // Retrying uses the same clip/asset and never duplicates the entry.
            guard note.sections[section].clips[index].asset == clip.asset else { throw NNStoreError.invalidDocument }
            if let transcript = clip.transcript { note.sections[section].clips[index].transcript = transcript }
        } else {
            note.sections[section].clips.append(clip)
        }
        if !note.assets.contains(clip.asset) { note.assets.append(clip.asset) }
        try context.storage.writeData(data, named: clip.asset)
        try commitAudioOrigin(note)
    }
    func saveAudioTranscript(_ transcript: NNClipTranscript, clipID: UUID, notebookID: UUID, sectionID: UUID) throws {
        guard transcript.isValid else { throw NNStoreError.invalidDocument }
        var note = try audioOriginNotebook(notebookID, sectionID: sectionID)
        guard let section = note.sections.firstIndex(where: { $0.id == sectionID }),
              let index = note.sections[section].clips.firstIndex(where: { $0.id == clipID }) else { throw NNStoreError.missingFile }
        // A transcript completion can update an existing recording only. It
        // cannot recreate a deleted clip, section, trashed note, or notebook.
        note.sections[section].clips[index].transcript = transcript
        try commitAudioOrigin(note)
    }
    private func commitAudioOrigin(_ value: NNNotebook) throws {
        guard storageAvailable,
              library.notebooks.contains(where: { $0.id == value.id && !$0.isTrashed }),
              !value.isTrashed else { throw NNStoreError.missingFile }
        var note = value; note.modified = Date()
        let filename = noteName(note.id)
        guard let previous = try context.storage.readData(named: filename) else { throw NNStoreError.missingFile }
        try context.storage.writeData(previous, named: "backup-" + filename)
        try context.storage.writeData(encoder.encode(note), named: filename)
        var updated = library
        guard let index = updated.notebooks.firstIndex(where: { $0.id == note.id }) else { throw NNStoreError.missingFile }
        updated.notebooks[index] = NNNotebookInfo(note)
        try context.storage.writeData(encoder.encode(updated), named: "neo-notes-library.json")
        if notebook?.id == note.id {
            notebook = note; hasUnsavedChanges = false
            saveTask?.cancel(); saveTask = nil; coalescedSnapshot = nil; clearHistory()
        }
        // An unrelated active note, its pending edits, camera and undo history
        // remain untouched. The index publishes only after both writes succeed.
        library = updated; libraryPreviews.clear()
    }

    /// Returns the now-unreferenced attachment only after both durable metadata
    /// writes succeed. The controller cancels work before calling this, then
    /// erases the returned payload. No stale Undo/backup may resurrect it.
    func purgeRecordingReferences(_ id: UUID, sectionID: UUID) throws -> String? {
        guard storageAvailable, var next = notebook,
              let index = next.sections.firstIndex(where: { $0.id == sectionID }),
              let clip = next.sections[index].clips.first(where: { $0.id == id }) else { throw NNStoreError.missingFile }
        next.sections[index].clips.removeAll { $0.id == id }
        for s in next.sections.indices {
            next.sections[s].audioCues.removeAll { $0.clipID == id }
            for c in next.sections[s].cards.indices where next.sections[s].cards[c].recordingID == id {
                next.sections[s].cards[c].recordingID = nil
                next.sections[s].cards[c].recordingTime = nil
            }
        }
        let stillUsed = next.sections.contains { section in
            section.clips.contains { $0.asset == clip.asset } || section.cards.contains { $0.asset == clip.asset }
        }
        if !stillUsed { next.assets.removeAll { $0 == clip.asset } }
        next.modified = Date()
        let payload = try encoder.encode(next)
        // The last-good backup must lose the references before the audio bytes.
        try context.storage.writeData(payload, named: "backup-" + noteName(next.id))
        try context.storage.writeData(payload, named: noteName(next.id))
        var updated = library
        let info = NNNotebookInfo(next)
        if let i = updated.notebooks.firstIndex(where: { $0.id == next.id }) { updated.notebooks[i] = info }
        else { updated.notebooks.append(info) }
        try context.storage.writeData(encoder.encode(updated), named: "neo-notes-library.json")
        notebook = next; library = updated; hasUnsavedChanges = false
        saveTask?.cancel(); saveTask = nil; coalescedSnapshot = nil; clearHistory()
        assetCache.clear()
        return stillUsed ? nil : clip.asset
    }
    func assetData(_ name: String) throws -> Data {
        guard Self.validAssetName(name), let data = try context.storage.readData(named: name), !data.isEmpty else {
            throw NNStoreError.missingFile
        }
        return data
    }
    func addAsset(_ data: Data, extension ext: String) throws -> String {
        guard data.count <= 100 * 1024 * 1024, ["pdf", "png", "jpg", "m4a"].contains(ext) else { throw NNStoreError.fileTooLarge }
        let name = "asset-\(UUID().uuidString).\(ext)"
        try context.storage.writeData(data, named: name)
        edit(recordUndo: false) { $0.assets.append(name) }
        return name
    }
    static func validAssetName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, ["pdf", "png", "jpg", "m4a"].contains(String(parts[1])), parts[0].hasPrefix("asset-") else { return false }
        return UUID(uuidString: String(parts[0].dropFirst(6))) != nil
    }
    func reloadImports() {
        guard storageAvailable, !loadingImports else { return }
        loadingImports = true; defer { loadingImports = false }
        do {
            let documents = try context.storage.listDocuments()
            for document in documents {
                let importID = String(describing: document.id)
                guard !library.incorporatedImports.contains(importID) else { continue }
                let url = try context.storage.documentURL(for: document)
                let ext = url.pathExtension.lowercased()
                guard ext == "pdf" || ["txt", "text"].contains(ext) else { continue }
                guard flush() else { return }
                let prior = notebook
                if ext == "pdf" { try createFromPDF(data: NNDocumentIO.validatedPDFData(from: url), title: url.deletingPathExtension().lastPathComponent) }
                else {
                    let text = try NNDocumentIO.textFromURL(url)
                    create(title: url.deletingPathExtension().lastPathComponent)
                    editSection { $0.cards.append(NNCard(kind: .text, rect: NNRect(x: -250, y: -300, width: 500, height: 650), text: text)) }
                }
                guard flush() else { return }
                library.incorporatedImports.append(importID)
                try saveLibrary()
                // Preserve the currently edited note while processing external imports.
                if let prior { notebook = prior; clearHistory() }
            }
        } catch { fail(error, prefix: "An incoming document could not be added.") }
    }
    func importFile(_ url: URL, intoCurrentSection: Bool) async {
        guard !busy, storageAvailable, active else { return }
        busy = true; defer { busy = false }
        do {
            let ext = url.pathExtension.lowercased()
            if ext == "neonote" || ext == "json" { try importBackup(url); return }
            let notebookID = notebook?.id, sectionID = section?.id
            let task = Task.detached(priority: .userInitiated) { () throws -> NNPreparedImport in
                try Task.checkCancellation()
                let payload: NNPreparedImport
                if ext == "pdf" { payload = .pdf(try NNDocumentIO.validatedPDFData(from: url)) }
                else if ext == "docx" { payload = .text(try NNDocumentIO.textFromDOCX(url), word: true) }
                else if ext == "txt" || ext == "text" { payload = .text(try NNDocumentIO.textFromURL(url), word: false) }
                else { throw NNStoreError.unsupportedFile }
                try Task.checkCancellation(); return payload
            }
            preparationTask = task
            defer { preparationTask = nil }
            let prepared = try await task.value
            guard active, !Task.isCancelled,
                  !intoCurrentSection || (notebook?.id == notebookID && section?.id == sectionID) else { return }
            let pdf: Data
            switch prepared {
            case .pdf(let data): pdf = data
            case .text(let text, let word):
                pdf = try NNDocumentIO.PDFData(fromPlainText: text, title: url.deletingPathExtension().lastPathComponent)
                if word { notice = NNL("Word text was imported. Original Word layout, images, equations and formatting are not preserved.") }
            }
            // Reflowed DOCX/text and PDFs all pass through the existing Neo PDF
            // validator and consent-by-selection route. No source file is edited.
            let temp = try NNTemporaryFiles.write(pdf, extension: "pdf")
            defer { NNTemporaryFiles.remove(temp) }
            let imported = try context.importDocument(from: temp)
            let importID = String(describing: imported.id)
            if intoCurrentSection, notebook != nil { try appendPDF(pdf) }
            else { try createFromPDF(data: pdf, title: url.deletingPathExtension().lastPathComponent) }
            guard flush() else { return }
            if !library.incorporatedImports.contains(importID) { library.incorporatedImports.append(importID) }
            try saveLibrary()
        } catch is CancellationError { }
        catch { if active { fail(error, prefix: "Import failed.") } }
    }
    private func createFromPDF(data: Data, title: String) throws {
        guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else { throw NNStoreError.invalidDocument }
        guard flush() else { throw NNStoreError.unsaved }
        create(title: title, layout: .canvas)
        try appendPDF(data)
    }
    private func appendPDF(_ data: Data) throws {
        guard let pdf = PDFDocument(data: data), !pdf.isLocked, (1...2000).contains(pdf.pageCount), let section else { throw NNStoreError.invalidDocument }
        let asset = try addAsset(data, extension: "pdf")
        var cards: [NNCard] = []
        var y = section.cards.map { $0.rect.y + $0.rect.height }.max().map { $0 + 40 } ?? -396
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { continue }
            let size = NNDocumentIO.pageSize(page)
            guard size.width > 0, size.height > 0 else { continue }
            let width = 612.0, height = width * size.height / size.width
            cards.append(NNCard(kind: .pdf, rect: NNRect(x: -width / 2, y: y, width: width, height: height), asset: asset, pdfPage: i, isLocked: true))
            y += height + 32
        }
        editSection { $0.cards.append(contentsOf: cards); $0.layout = .canvas; $0.paper = .blank }
    }
    func exportBackup() throws -> URL {
        guard let note = notebook, flush() else { throw NNStoreError.unsaved }
        var payload: [String: Data] = [:]
        var total = 0
        for name in note.assets {
            let bytes = try assetData(name); total += bytes.count
            guard total <= 64 * 1024 * 1024 else { throw NNStoreError.fileTooLarge }
            payload[name] = bytes
        }
        let backup = NNPortableNotebook(format: "com.tjokas.neo-notes", version: 1, notebook: note, assets: payload)
        let encoded = try encoder.encode(backup)
        guard encoded.count <= 100 * 1024 * 1024 else { throw NNStoreError.fileTooLarge }
        // A JSON extension keeps editable backups selectable without requiring
        // a new host UTI or an external import route for a proprietary suffix.
        return try NNTemporaryFiles.write(encoded, extension: "neonote.json")
    }
    private func importBackup(_ url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= 100 * 1024 * 1024 else { throw NNStoreError.fileTooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 100 * 1024 * 1024 else { throw NNStoreError.fileTooLarge }
        var backup = try decoder.decode(NNPortableNotebook.self, from: data)
        guard backup.format == "com.tjokas.neo-notes", backup.version == 1 else { throw NNStoreError.unsupportedVersion }
        try validate(backup.notebook)
        guard backup.assets.count <= 2000 else { throw NNStoreError.invalidDocument }
        var total = 0
        for (key, bytes) in backup.assets {
            guard Self.validAssetName(key), bytes.count <= 100 * 1024 * 1024 else { throw NNStoreError.invalidDocument }
            total += bytes.count; guard total <= 64 * 1024 * 1024 else { throw NNStoreError.fileTooLarge }
            if key.hasSuffix(".pdf") {
                guard let doc = PDFDocument(data: bytes), !doc.isLocked, (1...2000).contains(doc.pageCount) else { throw NNStoreError.invalidDocument }
            } else if key.hasSuffix(".png") || key.hasSuffix(".jpg") {
                guard let image = UIImage(data: bytes), image.size.width * image.size.height <= 40_000_000 else { throw NNStoreError.invalidDocument }
            }
        }
        let required = Set(backup.notebook.assets)
        guard required.isSubset(of: Set(backup.assets.keys)) else { throw NNStoreError.missingFile }
        guard flush() else { throw NNStoreError.unsaved }
        // Remap asset names to prevent an imported backup overwriting an existing notebook.
        var remap: [String: String] = [:]
        for old in required {
            guard let bytes = backup.assets[old] else { throw NNStoreError.missingFile }
            let ext = (old as NSString).pathExtension
            let new = "asset-\(UUID().uuidString).\(ext)"
            try context.storage.writeData(bytes, named: new); remap[old] = new
        }
        backup.notebook.id = UUID(); backup.notebook.folderID = nil
        backup.notebook.isTrashed = false; backup.notebook.modified = Date()
        backup.notebook.assets = required.compactMap { remap[$0] }
        for s in backup.notebook.sections.indices {
            for c in backup.notebook.sections[s].cards.indices {
                if let old = backup.notebook.sections[s].cards[c].asset { backup.notebook.sections[s].cards[c].asset = remap[old] }
            }
            for c in backup.notebook.sections[s].clips.indices {
                let old = backup.notebook.sections[s].clips[c].asset
                guard let new = remap[old] else { throw NNStoreError.missingFile }
                backup.notebook.sections[s].clips[c].asset = new
            }
        }
        notebook = backup.notebook; clearHistory(); hasUnsavedChanges = true; _ = flush()
    }
    private func validate(_ note: NNNotebook) throws {
        guard note.schema == 1 else { throw NNStoreError.unsupportedVersion }
        guard !note.sections.isEmpty, note.sections.count <= 200,
              Set(note.sections.map(\.id)).count == note.sections.count,
              note.assets.allSatisfy(Self.validAssetName), note.assets.count <= 2000 else { throw NNStoreError.invalidDocument }
        for s in note.sections {
            guard s.ink.records.count <= 100_000, s.cards.count <= 20_000,
                  Set(s.ink.records.map(\.id)).count == s.ink.records.count,
                  Set(s.cards.map(\.id)).count == s.cards.count,
                  Set(s.bookmarks.map(\.id)).count == s.bookmarks.count,
                  Set(s.clips.map(\.id)).count == s.clips.count,
                  s.ink.viewport.x.isFinite, s.ink.viewport.y.isFinite,
                  s.ink.viewport.scale.isFinite, (1.0 / 4096...4096).contains(s.ink.viewport.scale),
                  abs(s.ink.viewport.x) <= 1e12, abs(s.ink.viewport.y) <= 1e12,
                  (1...2000).contains(s.pageCount) else { throw NNStoreError.invalidDocument }
            for c in s.cards {
                guard c.rect.isValid, c.text.utf8.count <= 4 * 1024 * 1024,
                      c.fontSize.isFinite, (0.0001...1e6).contains(c.fontSize), c.pdfPage >= 0,
                      c.sourceInkBounds == nil || c.sourceInkBounds?.isValid == true,
                      c.asset == nil || note.assets.contains(c.asset ?? "") else { throw NNStoreError.invalidDocument }
            }
            for r in s.ink.records {
                guard r.isGeometricallyValid,
                      [r.originX, r.originY, r.worldPerPoint, r.width, r.height].allSatisfy(\.isFinite),
                      abs(r.originX) <= 1e12, abs(r.originY) <= 1e12,
                      r.worldPerPoint > 0, r.width >= 0, r.height >= 0, r.data.count <= 16 * 1024 * 1024,
                      (try? PKDrawing(data: r.data).strokes.count) == 1 else { throw NNStoreError.invalidDocument }
            }
            for b in s.bookmarks {
                guard b.viewport.x.isFinite, b.viewport.y.isFinite, b.viewport.scale.isFinite,
                      abs(b.viewport.x) <= 1e12, abs(b.viewport.y) <= 1e12,
                      (NNViewport.minimumScale...NNViewport.maximumScale).contains(b.viewport.scale) else { throw NNStoreError.invalidDocument }
            }
            for clip in s.clips {
                guard note.assets.contains(clip.asset), clip.asset.hasSuffix(".m4a"),
                      clip.duration.isFinite, clip.duration >= 0, clip.duration <= 7201,
                      clip.transcript?.isValid != false else { throw NNStoreError.invalidDocument }
            }
            guard s.audioCues.count <= 20_000 else { throw NNStoreError.invalidDocument }
            for cue in s.audioCues {
                guard cue.seconds.isFinite, (0...7201).contains(cue.seconds),
                      cue.viewport == cue.viewport.sanitized else { throw NNStoreError.invalidDocument }
            }
        }
    }
    private func noteName(_ id: UUID) -> String { "notebook-\(id.uuidString).json" }
    private func saveLibrary() throws { try context.storage.writeData(encoder.encode(library), named: "neo-notes-library.json") }
    func fail(_ error: Error, prefix: String = "Something went wrong.") {
        let detail: String
        if let e = error as? NNStoreError { detail = NNL(e.messageKey) }
        else if let e = error as? NNDocumentError { detail = NNL(e.messageKey) }
        else if let e = error as? NNAudioCaptureError { detail = NNL(e.messageKey) }
        else { detail = error.localizedDescription }
        self.error = NNL(prefix) + "\n" + detail
    }
}

enum NNStoreError: Error {
    case missingFile, unsupportedVersion, invalidDocument, fileTooLarge, unsupportedFile, unsaved
    var messageKey: String {
        switch self {
        case .missingFile: return "A notebook attachment is missing."
        case .unsupportedVersion: return "This notebook uses a newer file format."
        case .invalidDocument: return "The document is damaged or contains unsupported data."
        case .fileTooLarge: return "This file exceeds the supported size limit."
        case .unsupportedFile: return "Choose a PDF, DOCX, UTF-8 text file or Neo Notes backup."
        case .unsaved: return "Save the current notebook before continuing."
        }
    }
}

@MainActor enum NNTemporaryFiles {
    static func write(_ data: Data, extension ext: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NeoNotes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        let url = directory.appendingPathComponent("NeoNotes.\(ext)")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
    static func remove(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("NeoNotes-"),
              folder.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

extension UIColor {
    convenience init(nnHex: String) {
        let cleaned = nnHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let value = UInt64(cleaned, radix: 16) ?? 0x25283D
        self.init(red: CGFloat((value >> 16) & 255) / 255,
                  green: CGFloat((value >> 8) & 255) / 255,
                  blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    var nnHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return "25283D" }
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}


// MARK: - SOURCE: NNRenderingAudio.swift

import SwiftUI
import UIKit
import PDFKit
import PencilKit
import AVFoundation
import ImageIO

@MainActor struct NNMathPresentation {
    var byCard: [UUID: [NNMathLineResult]] = [:]
    init(section: NNSection) {
        var locations: [UUID] = []
        var sources: [String] = []
        for card in section.cards where card.kind == .math || card.kind == .text {
            for line in card.text.components(separatedBy: .newlines) {
                let source = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if card.kind == .math || Self.isMathCandidate(source) {
                    if !source.isEmpty { locations.append(card.id); sources.append(source) }
                }
            }
        }
        let results = NNMathEngine.recalculate(sources, angleMode: section.angleMode)
        for (id, result) in zip(locations, results) { byCard[id, default: []].append(result) }
    }
    static func isMathCandidate(_ source: String) -> Bool {
        guard source.count <= NNMathEngine.maximumCharacters, source.contains("=") else { return false }
        let parts = source.components(separatedBy: "=")
        if source.hasSuffix("="), parts.count == 2 { return !parts[0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard parts.count == 2 || (parts.count == 3 && parts.last == "") else { return false }
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.count <= 32 && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
    func display(_ result: NNMathLineResult, locale: Locale) -> String {
        if let value = result.value { return NNMathEngine.format(value, locale: locale) }
        if let error = result.error { return NNL(error.messageKey) + (error.detail.map { " (\($0))" } ?? "") }
        return "—"
    }
}

@MainActor final class NNAssetCache: NSObject {
    weak var store: NNStore?
    private var pdfs = NNBoundedDisplayCache<String, PDFDocument>(costLimit: 112 * 1024 * 1024, countLimit: 3)
    private var images = NNBoundedDisplayCache<String, UIImage>(costLimit: 32 * 1024 * 1024, countLimit: 24)
    private var failed: Set<String> = []
    init(store: NNStore) {
        self.store = store
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }
    func pdf(_ name: String) -> PDFDocument? {
        if let cached = pdfs.value(for: name) { return cached }
        guard !failed.contains(name), let data = try? store?.assetData(name), let doc = PDFDocument(data: data), !doc.isLocked else {
            rememberFailure(name); return nil
        }
        pdfs.insert(doc, for: name, cost: data.count); return doc
    }
    func image(_ name: String) -> UIImage? {
        if let cached = images.value(for: name) { return cached }
        guard !failed.contains(name), let data = try? store?.assetData(name),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2_048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            rememberFailure(name); return nil
        }
        let image = UIImage(cgImage: pixels)
        images.insert(image, for: name, cost: pixels.bytesPerRow * pixels.height)
        return image
    }
    func clear() { pdfs.removeAll(); images.removeAll(); failed = [] }
    private func rememberFailure(_ name: String) {
        if failed.count >= 256 { failed.removeAll() }
        failed.insert(name)
    }
    @objc private func memoryWarning() { clear() }
}

@MainActor enum NNPageRenderer {
    static let paperSize = CGSize(width: 612, height: 792)
    static func pageRect(_ index: Int) -> CGRect {
        CGRect(x: -306, y: -396 + CGFloat(index) * 824, width: 612, height: 792)
    }
    static func pageRect(_ index: Int, section: NNSection) -> CGRect {
        let size = section.paperSize
        return CGRect(x: -size.width / 2, y: -size.height / 2 + CGFloat(index) * (size.height + 32),
                      width: size.width, height: size.height)
    }
    static func bounds(of section: NNSection) -> CGRect {
        var rect = CGRect.null
        for card in section.cards where card.rect.isValid { rect = rect.union(card.rect.cgRect) }
        for record in section.ink.records where record.isGeometricallyValid { rect = rect.union(record.worldBounds) }
        if section.layout == .pages {
            for page in 0..<max(1, min(2_000, section.pageCount)) { rect = rect.union(pageRect(page, section: section)) }
        }
        if rect.isNull || rect.isEmpty || !rect.width.isFinite || !rect.height.isFinite { return pageRect(0, section: section) }
        return rect
    }
    static func draw(section: NNSection, cache: NNAssetCache, math: NNMathPresentation,
                     locale: Locale, context: CGContext, viewport: NNViewport, size: CGSize,
                     selectedCard: UUID? = nil, exporting: Bool = false) {
        context.saveGState(); UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext(); context.restoreGState() }
        let screen = CGRect(origin: .zero, size: size)
        context.setFillColor(UIColor(nnHex: section.layout == .pages ? "EDEEF2" : section.paperHex).cgColor)
        context.fill(screen)
        if section.layout == .pages {
            for i in 0..<max(1, min(2_000, section.pageCount)) {
                let rect = transform(pageRect(i, section: section), viewport: viewport, size: size)
                guard rect.intersects(screen) else { continue }
                context.saveGState()
                if max(rect.width, rect.height) <= 8_192 {
                    context.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: UIColor.black.withAlphaComponent(0.08).cgColor)
                }
                context.setFillColor(UIColor(nnHex: section.paperHex).cgColor); context.fill(rect)
                context.restoreGState()
                context.saveGState(); context.clip(to: rect)
                drawPattern(section.paper, spacing: section.paperSpacing, in: context, viewport: viewport, size: size)
                context.restoreGState()
            }
        } else { drawPattern(section.paper, spacing: section.paperSpacing, in: context, viewport: viewport, size: size) }
        for card in section.cards where card.kind != .tape {
            let r = transform(card.rect.cgRect, viewport: viewport, size: size)
            guard r.intersects(screen), r.width > 0.3, r.height > 0.3 else { continue }
            context.saveGState(); context.clip(to: r)
            switch card.kind {
            case .pdf:
                context.setFillColor(UIColor.white.cgColor); context.fill(r)
                if let name = card.asset, let p = cache.pdf(name)?.page(at: card.pdfPage) {
                    NNDocumentIO.drawPDFPage(p, in: r, context: context)
                } else { placeholder("Attachment unavailable", rect: r, context: context) }
            case .image:
                if let name = card.asset, let image = cache.image(name) { image.draw(in: r) }
                else { placeholder("Attachment unavailable", rect: r, context: context) }
            case .text:
                context.setFillColor(UIColor(nnHex: card.backgroundHex).withAlphaComponent(0.96).cgColor)
                context.fill(r)
                let inset = min(card.fontSize * viewport.scale * 0.6, r.width / 10)
                let textRect = r.insetBy(dx: inset, dy: inset)
                drawScaledText(card.text, in: textRect, pointSize: card.fontSize * viewport.scale,
                               weight: card.isBold ? .semibold : .regular, color: UIColor(nnHex: card.colorHex))
                if let results = math.byCard[card.id], !results.isEmpty {
                    let summary = results.map { math.display($0, locale: locale) }.joined(separator: "  ·  ")
                    let h = min(r.height / 3, max(22, 32 * viewport.scale))
                    let band = CGRect(x: r.minX, y: r.maxY - h, width: r.width, height: h)
                    context.setFillColor(UIColor(nnHex: "EFEDFF").cgColor); context.fill(band)
                    drawText(summary, in: band.insetBy(dx: 8, dy: 4), font: .monospacedSystemFont(ofSize: max(8, min(24, 15 * viewport.scale)), weight: .medium), color: UIColor(nnHex: "5144AF"))
                }
            case .math:
                if card.automatic {
                    // Vision's prose confidence can be low for a correctly
                    // transcribed equation. Evaluate valid syntax and expose
                    // the transcription so the person can check/correct it.
                    if card.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("="),
                       let result = math.byCard[card.id]?.first, result.value != nil {
                        let answerRect = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.65)
                        let sourceRect = CGRect(x: r.minX, y: answerRect.maxY, width: r.width, height: r.height * 0.35)
                        drawScaledText(math.display(result, locale: locale), in: answerRect,
                                       pointSize: card.fontSize * viewport.scale,
                                       weight: .medium, color: UIColor(nnHex: card.colorHex))
                        let uncertain = card.recognitionConfidence.map { $0 < 0.5 } ?? (card.recognizedUsing == "Needs review")
                        drawScaledText(card.text, in: sourceRect,
                                       pointSize: min(12, card.fontSize * viewport.scale * 0.5),
                                       weight: .regular, color: uncertain ? .systemOrange : .secondaryLabel)
                    } else {
                        drawScaledText(NNL("Check calculation"), in: r,
                                       pointSize: min(18, card.fontSize * viewport.scale),
                                       weight: .medium, color: .systemOrange)
                    }
                    break
                }
                context.setFillColor(UIColor(nnHex: "F1EFFF").withAlphaComponent(0.96).cgColor)
                context.fill(r)
                let results = math.byCard[card.id] ?? []
                let lines = results.map { result -> String in
                    let source = result.source.hasSuffix("=") ? String(result.source.dropLast()) : result.source
                    return source + "  →  " + math.display(result, locale: locale)
                }
                let text = lines.isEmpty ? card.text : lines.joined(separator: "\n")
                let mathInset = min(r.height / 6, card.fontSize * viewport.scale / 2)
                drawScaledText(text, in: r.insetBy(dx: mathInset, dy: mathInset), pointSize: card.fontSize * viewport.scale,
                               weight: .medium, color: UIColor(nnHex: "5144AF"), monospaced: true)
            case .tape:
                break // Study tape is rendered above ink by drawForeground.
            }
            context.restoreGState()
            if selectedCard == card.id && !exporting {
                context.setStrokeColor(UIColor(nnHex: "7064DC").cgColor); context.setLineWidth(2)
                context.setLineDash(phase: 0, lengths: [5, 3]); context.stroke(r.insetBy(dx: -2, dy: -2)); context.setLineDash(phase: 0, lengths: [])
            }
        }
    }
    static func drawForeground(section: NNSection, context: CGContext, viewport: NNViewport, size: CGSize, exporting: Bool = false) {
        context.saveGState(); UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext(); context.restoreGState() }
        let screen = CGRect(origin: .zero, size: size)
        for card in section.cards where card.kind == .tape {
            let r = transform(card.rect.cgRect, viewport: viewport, size: size)
            guard r.intersects(screen) else { continue }
            context.setFillColor(UIColor(nnHex: card.backgroundHex).withAlphaComponent(card.isRevealed ? 0.15 : 1).cgColor)
            context.fill(r)
            if !card.isRevealed && !exporting {
                drawText(NNL("Tap to reveal"), in: r.insetBy(dx: 8, dy: 5), font: .systemFont(ofSize: min(18, max(10, r.height / 3))), color: .darkGray)
            }
        }
    }
    private static func transform(_ rect: CGRect, viewport: NNViewport, size: CGSize) -> CGRect {
        viewport.screenRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height, in: size)
    }
    private static func drawText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph], context: nil)
    }
    private static func drawScaledText(_ text: String, in rect: CGRect, pointSize: Double,
                                       weight: UIFont.Weight, color: UIColor, monospaced: Bool = false) {
        guard pointSize.isFinite, pointSize > 0, rect.width > 0, rect.height > 0,
              let context = UIGraphicsGetCurrentContext() else { return }
        // Keep font objects at normal point size even at extreme canvas zoom.
        // Scale the graphics transform so layout and vector text remain correct.
        let factor = pointSize / 24
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY); context.scaleBy(x: factor, y: factor)
        let logicalRect = CGRect(x: 0, y: 0, width: rect.width / factor, height: rect.height / factor)
        drawText(text, in: logicalRect,
                 font: monospaced ? .monospacedSystemFont(ofSize: 24, weight: weight) : .systemFont(ofSize: 24, weight: weight), color: color)
    }
    private static func placeholder(_ key: String, rect: CGRect, context: CGContext) {
        context.setFillColor(UIColor.systemGray5.cgColor); context.fill(rect)
        drawText(NNL(key), in: rect.insetBy(dx: 12, dy: 12), font: .systemFont(ofSize: 14), color: .secondaryLabel)
    }
    private static func drawPattern(_ paper: NNPaper, spacing: Double, in ctx: CGContext, viewport: NNViewport, size: CGSize) {
        guard paper != .blank, viewport.scale.isFinite, viewport.scale > 0 else { return }
        let base = spacing.isFinite ? min(72, max(8, spacing)) : 24
        let exponent = max(0, ceil(log2(12 / (base * viewport.scale))))
        let stepWorld = base * pow(2, exponent), step = stepWorld * viewport.scale
        guard step.isFinite, step >= 8 else { return }
        let left = viewport.x - size.width / (2 * viewport.scale)
        let top = viewport.y - size.height / (2 * viewport.scale)
        let startX = (floor(left / stepWorld) * stepWorld - left) * viewport.scale
        let startY = (floor(top / stepWorld) * stepWorld - top) * viewport.scale
        ctx.setStrokeColor(UIColor(nnHex: "B0B8CD").withAlphaComponent(0.34).cgColor)
        ctx.setFillColor(UIColor(nnHex: "8F99B3").withAlphaComponent(0.45).cgColor); ctx.setLineWidth(0.6)
        let columns = min(300, Int(ceil(size.width / step)) + 2)
        let rows = min(300, Int(ceil(size.height / step)) + 2)
        for y in 0..<rows {
            let sy = startY + Double(y) * step
            if paper == .dots {
                for x in 0..<columns { ctx.fillEllipse(in: CGRect(x: startX + Double(x) * step, y: sy, width: 1.4, height: 1.4)) }
            } else { ctx.move(to: CGPoint(x: 0, y: sy)); ctx.addLine(to: CGPoint(x: size.width, y: sy)) }
        }
        if paper == .grid {
            for x in 0..<columns { let sx = startX + Double(x) * step; ctx.move(to: CGPoint(x: sx, y: 0)); ctx.addLine(to: CGPoint(x: sx, y: size.height)) }
        }
        ctx.strokePath()
    }
}

@MainActor enum NNExporter {
    static func PDF(section: NNSection, cache: NNAssetCache, locale: Locale,
                    viewport: NNViewport? = nil, viewportSize: CGSize = CGSize(width: 1024, height: 768)) throws -> URL {
        for card in section.cards {
            if card.kind == .pdf {
                guard let asset = card.asset, cache.pdf(asset)?.page(at: card.pdfPage) != nil else { throw NNStoreError.missingFile }
            } else if card.kind == .image {
                guard let asset = card.asset, cache.image(asset) != nil else { throw NNStoreError.missingFile }
            }
        }
        let math = NNMathPresentation(section: section)
        var cameras: [NNViewport] = []
        let pageSize: CGSize
        if let viewport {
            pageSize = CGSize(width: max(1, min(2048, viewportSize.width)), height: max(1, min(2048, viewportSize.height)))
            let factor = min(pageSize.width / max(1, viewportSize.width), pageSize.height / max(1, viewportSize.height))
            cameras = [NNViewport(x: viewport.x, y: viewport.y, scale: viewport.scale * factor)]
        } else {
            pageSize = section.paperSize
            let bounds = NNPageRenderer.bounds(of: section)
            let pageRects: [CGRect]
            if section.layout == .pages { pageRects = (0..<section.pageCount).map { NNPageRenderer.pageRect($0, section: section) } }
            else { pageRects = section.cards.filter { $0.kind == .pdf }.map { $0.rect.cgRect } }
            let itemBounds = section.ink.records.map(\.worldBounds) + section.cards.filter { section.layout == .pages || $0.kind != .pdf }.map { $0.rect.cgRect }
            cameras = NNExportPlan.cameras(bounds: bounds, preferredPages: pageRects, content: itemBounds,
                                           pageSize: pageSize, maximumPages: 100)
        }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        let data = renderer.pdfData { output in
            for camera in cameras {
                output.beginPage()
                NNPageRenderer.draw(section: section, cache: cache, math: math, locale: locale,
                                    context: output.cgContext, viewport: camera, size: pageSize, exporting: true)
                NNInkRenderer.render(state: section.ink, in: output.cgContext, viewport: camera, size: pageSize, rasterScale: 2, paperBounds: section.canvasPaperBounds)
                NNPageRenderer.drawForeground(section: section, context: output.cgContext, viewport: camera, size: pageSize, exporting: true)
            }
        }
        return try NNTemporaryFiles.write(data, extension: "pdf")
    }
}



// MARK: - SOURCE: NNAudioCapture.swift

// A single microphone tap writes the durable archive and feeds local recognizers.
// The audio callback never runs inference, performs disk I/O, or grows an unbounded queue.
import Foundation
import AVFoundation

struct NNLiveAudioChunk: Sendable {
    let url: URL
    let start: Double
    let end: Double
}

enum NNAudioCaptureError: Error, LocalizedError {
    case invalidFormat, bufferOverflow, copyingFailed, durationLimitReached
    var messageKey: String {
        switch self {
        case .durationLimitReached: return "Recording stopped at the two-hour limit."
        case .invalidFormat: return "The microphone audio format is unavailable."
        case .bufferOverflow: return "Recording stopped because audio could not be saved fast enough. The saved portion is retained."
        case .copyingFailed: return "Recording stopped because an audio buffer could not be copied. The saved portion is retained."
        }
    }
    var errorDescription: String? { messageKey }
}

/// `@unchecked Sendable` is confined to this queue-owned audio writer. AVAudioFile,
/// retained PCM buffers and ring state are used only on `queue`; counters and
/// admission are under `lock`. Callbacks contain only value data or immutable PCM.
final class NNAudioCaptureWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "NeoNotes.audio.archive", qos: .userInitiated)
    private let lock = NSLock()
    private let admittedCopies = DispatchGroup()
    private var acceptsBuffers = true
    private var queuedBuffers = 0
    private var publishedDuration = 0.0
    private var reportedFailure = false
    private let format: AVAudioFormat
    private var archive: AVAudioFile?
    private let chunkDirectory: URL?
    private var chunkFile: AVAudioFile?
    private var chunkURL: URL?
    private var chunkStartFrame: Int64 = 0
    private var writtenFrames: Int64 = 0
    private var chunkFrames: Int64 = 0
    private var overlap: [AVAudioPCMBuffer] = []
    private var overlapFrames: Int64 = 0
    private let onChunk: @Sendable (NNLiveAudioChunk) -> Void
    private let onError: @Sendable (Error) -> Void
    private let onPCM: @Sendable (AVAudioPCMBuffer) -> Void
    private var archiveError: Error?
    private var chunkingEnabled: Bool

    init(url: URL, format: AVAudioFormat, chunkDirectory: URL?,
         onPCM: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
         onChunk: @escaping @Sendable (NNLiveAudioChunk) -> Void,
         onError: @escaping @Sendable (Error) -> Void) throws {
        guard format.sampleRate > 0, format.channelCount > 0, format.channelCount <= 8 else {
            throw NNAudioCaptureError.invalidFormat
        }
        self.format = format; self.chunkDirectory = chunkDirectory
        self.onPCM = onPCM; self.onChunk = onChunk; self.onError = onError
        chunkingEnabled = chunkDirectory != nil
        // Use the input's processing format; the file converts PCM to AAC.
        archive = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateKey: 64_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    var duration: Double { lock.lock(); defer { lock.unlock() }; return publishedDuration }

    func append(_ source: AVAudioPCMBuffer) {
        lock.lock()
        guard acceptsBuffers else { lock.unlock(); return }
        guard queuedBuffers < 64 else {
            acceptsBuffers = false; let report = !reportedFailure; reportedFailure = true; lock.unlock()
            if report { onError(NNAudioCaptureError.bufferOverflow) }; return
        }
        queuedBuffers += 1; admittedCopies.enter(); lock.unlock()
        guard let copy = Self.copy(source) else {
            lock.lock(); queuedBuffers -= 1; acceptsBuffers = false
            let report = !reportedFailure; reportedFailure = true; lock.unlock()
            admittedCopies.leave()
            if report { onError(NNAudioCaptureError.copyingFailed) }; return
        }
        queue.async { [self] in
            defer { lock.lock(); queuedBuffers -= 1; lock.unlock() }
            guard archiveError == nil, let archive else { return }
            guard writtenFrames + Int64(copy.frameLength) <= Int64(format.sampleRate * 7_200) else {
                archiveError = NNAudioCaptureError.durationLimitReached
                lock.lock(); acceptsBuffers = false
                let report = !reportedFailure; reportedFailure = true; lock.unlock()
                if report { onError(NNAudioCaptureError.durationLimitReached) }; return
            }
            do {
                try archive.write(from: copy)
                writtenFrames += Int64(copy.frameLength)
                lock.lock(); publishedDuration = Double(writtenFrames) / format.sampleRate; lock.unlock()
            } catch {
                archiveError = error
                lock.lock(); acceptsBuffers = false
                let report = !reportedFailure; reportedFailure = true; lock.unlock()
                if report { onError(error) }; return
            }
            // Transcription failure cannot invalidate the independent archive.
            onPCM(copy)
            if chunkingEnabled {
                do { try appendChunk(copy) }
                catch {
                    chunkingEnabled = false; chunkFile = nil
                    if let chunkURL { try? FileManager.default.removeItem(at: chunkURL) }
                    chunkURL = nil; overlap.removeAll(); overlapFrames = 0
                    // A nil chunk stream leaves the full archive available afterward.
                    // This callback is separately identified so capture is not stopped.
                    onError(NNChunkWriterError(underlying: error))
                }
            }
        }
        admittedCopies.leave() // The serial write is now queued before finish can drain.
    }

    /// Stop/remove the AVAudioEngine tap first. The bounded writer queue is
    /// drained before the host may close or lock this notebook. Model inference
    /// is never awaited here. This makes the saved audio independent of view life.
    func finish() -> Double {
        lock.lock(); acceptsBuffers = false; lock.unlock()
        admittedCopies.wait()
        return queue.sync {
            archive = nil
            emitChunk()
            overlap.removeAll(); overlapFrames = 0
            return Double(writtenFrames) / format.sampleRate
        }
    }

    private func appendChunk(_ buffer: AVAudioPCMBuffer) throws {
        guard let chunkDirectory else { return }
        if chunkFile == nil {
            let url = chunkDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
            chunkURL = url
            chunkFile = try AVAudioFile(forWriting: url, settings: format.settings,
                                        commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            chunkStartFrame = writtenFrames - Int64(buffer.frameLength) - overlapFrames
            chunkFrames = 0
            for previous in overlap { try chunkFile?.write(from: previous); chunkFrames += Int64(previous.frameLength) }
        }
        try chunkFile?.write(from: buffer); chunkFrames += Int64(buffer.frameLength)
        overlap.append(buffer); overlapFrames += Int64(buffer.frameLength)
        // Retain at most ~1 second, in original buffers, with no whole-recording PCM array.
        while overlap.count > 1, overlapFrames > Int64(format.sampleRate) {
            overlapFrames -= Int64(overlap.removeFirst().frameLength)
        }
        // Six-second windows with about one-second overlap. End-to-end latency
        // additionally includes inference; these are explicitly provisional captions.
        if chunkFrames >= Int64(format.sampleRate * 6) { emitChunk() }
    }

    private func emitChunk() {
        guard let url = chunkURL else { return }
        chunkFile = nil; chunkURL = nil
        if chunkFrames > Int64(format.sampleRate * 0.25) {
            onChunk(.init(url: url, start: max(0, Double(chunkStartFrame) / format.sampleRate),
                          end: Double(writtenFrames) / format.sampleRate))
        } else { try? FileManager.default.removeItem(at: url) }
        chunkFrames = 0
    }

    private static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let result = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else { return nil }
        result.frameLength = source.frameLength
        let input = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let output = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
        guard input.count == output.count else { return nil }
        for index in 0..<input.count {
            guard let src = input[index].mData, let dst = output[index].mData,
                  output[index].mDataByteSize >= input[index].mDataByteSize else { return nil }
            memcpy(dst, src, Int(input[index].mDataByteSize))
            output[index].mDataByteSize = input[index].mDataByteSize
        }
        return result
    }
}

struct NNChunkWriterError: Error { let underlying: Error }


// MARK: - SOURCE: NNAudioController.swift

import SwiftUI
import UIKit
import AVFoundation
import Combine
import os

@MainActor enum NNSpeechDevice {
    static func snapshot() -> NNSpeechDeviceSnapshot {
        let p = ProcessInfo.processInfo
        let heat: NNSpeechDeviceSnapshot.Heat
        switch p.thermalState {
        case .nominal: heat = .nominal
        case .fair: heat = .fair
        case .serious: heat = .serious
        case .critical: heat = .critical
        @unknown default: heat = .serious
        }
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        return .init(physicalMemory: p.physicalMemory, availableMemory: UInt64(os_proc_available_memory()),
                     heat: heat, lowPowerMode: p.isLowPowerModeEnabled, simulator: simulator)
    }
}

extension NNWhisperModelID {
    // Conservative admission budgets for this implementation, not published
    // device guarantees. Validate latency/peak memory on the shipping devices.
    var initialMemoryBudget: UInt64 {
        switch self {
        case .base: return 1_024 * 1_024 * 1_024
        case .small: return 2 * 1_024 * 1_024 * 1_024
        case .largeV3Turbo: return 3 * 1_024 * 1_024 * 1_024
        }
    }
}

@MainActor final class NNAudioController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var recordingID: UUID?
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var playingID: UUID?
    @Published private(set) var playbackTime: Double = 0
    @Published private(set) var isStarting = false
    @Published private(set) var isFinalizing = false
    @Published private(set) var isCancellingTranscription = false
    @Published private(set) var pendingRecordingURL: URL?
    @Published private(set) var liveSegments: [NNTranscriptSegment] = []
    @Published private(set) var liveIsProvisional = false
    @Published private(set) var transcriptionNotice: String?
    @Published private(set) var speechStorageIssue: String?
    @Published private(set) var isEnablingCaptions = false
    @Published private(set) var playbackRate: Float = 1
    @Published private(set) var transcribingClipID: UUID?
    @Published private(set) var transcriptionProgress = 0.0
    @Published private(set) var appleAvailability: NNAppleSpeechAvailability?
    @Published private(set) var isInstallingAppleLanguage = false
    @Published private(set) var device = NNSpeechDevice.snapshot()
    @Published private var pendingTranscript: PendingTranscript?
    let whisper: NNWhisperService
    private let apple = NNAppleSpeechService()
    private weak var store: NNStore?
    private let runtime: NeoNotesRuntime
    private let runtimeIsBoundToContext: Bool
    private var engine: AVAudioEngine?
    private var writer: NNAudioCaptureWriter?
    private var player: AVAudioPlayer?
    private var recordingURL: URL?
    private var playingURL: URL?
    private var playingNotebook: UUID?
    private var chunkDirectory: URL?
    private var recordingSection: UUID?
    private var recordingNotebook: UUID?
    private var startingOrigin: (notebook: UUID, section: UUID)?
    private var transcribingNotebook: UUID?
    private var transcribingSection: UUID?
    private var recordingSettings = NNTranscriptionPreferences()
    private var pendingRecording: PendingRecording?
    private var currentClipID: UUID?
    private var sessionID = UUID()
    private var startGeneration: UInt64 = 0
    private var transcriptionGeneration = UUID()
    private var deletedClips: [UUID: Set<UUID>] = [:]
    private var isActive = true
    private var appleRunning = false
    private var appleTimelineOffset = 0.0
    private var applePrefix: [NNTranscriptSegment] = []
    private var liveWhisperEnabled = false
    private var transcriptionSuppressed = false
    private var cancellationTask: Task<Void, Never>?
    private var pendingChunk: NNLiveAudioChunk?
    private var liveTask: Task<Void, Never>?
    private var finalizationTask: Task<Void, Never>?
    private var postTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var microphoneObserver: UUID?
    private var speechObserver: UUID?
    private var downloadObserver: UUID?
    private var subscriptions: Set<AnyCancellable> = []
    private struct PendingRecording {
        var id: UUID; var section: UUID; var notebook: UUID; var duration: Double
        var asset: String?; var transcript: NNClipTranscript?
        var created = Date()
    }
    private struct PendingTranscript {
        var clip: UUID; var section: UUID; var notebook: UUID; var transcript: NNClipTranscript
    }

    init(store: NNStore, runtime: NeoNotesRuntime) {
        self.store = store; self.runtime = runtime
        runtimeIsBoundToContext = runtime.configureDefaults(context: store.context)
        let directory: URL?
        var storageIssue: String?
        do { directory = runtimeIsBoundToContext ? try runtime.whisperModelDirectory?() : nil }
        catch { directory = nil; storageIssue = error.localizedDescription }
        whisper = NNWhisperService(modelDirectory: directory)
        super.init()
        speechStorageIssue = runtimeIsBoundToContext ? storageIssue : NNL("Reopen Neo Notes to use audio with this profile.")
        whisper.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        microphoneObserver = runtime.observeMicrophoneRevocation { [weak self] in self?.stopAll() }
        speechObserver = runtime.observeTranscriptionRevocation { [weak self] in self?.cancelTranscription() }
        downloadObserver = runtime.observeModelDownloadRevocation { [weak self] in self?.cancelDownloads() }
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stopAll() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let value = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue ?? 0
            let reason = AVAudioSession.RouteChangeReason(rawValue: value)
            // setCategory/setActive also generate route notifications. React to
            // actual device changes, not the category change made by this app.
            guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable || reason == .routeConfigurationChange else { return }
            Task { @MainActor in
                guard let self, self.engine != nil || self.player != nil else { return }
                self.stopAll()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkResourcePressure() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.cancelTranscription()
                self.transcriptionNotice = NNL("Transcription paused to free memory. Your recording continues.")
            }
        })
    }

    var supported: Bool { runtimeIsBoundToContext && runtime.microphoneConsentIsCurrent != nil }
    var transcriptionSupported: Bool { runtimeIsBoundToContext && runtime.requestTranscriptionAccess != nil && runtime.transcriptionConsentIsCurrent != nil }
    var downloadSupported: Bool { runtimeIsBoundToContext && runtime.requestModelDownload != nil && runtime.modelDownloadConsentIsCurrent != nil }
    var recordingCue: (UUID, Double)? {
        guard recordingNotebook == store?.notebook?.id else { return nil }
        return recordingID.map { ($0, elapsed) }
    }
    /// The latest capture remains discoverable from the Library after stopping.
    var originNotebookID: UUID? {
        pendingRecording?.notebook ?? pendingTranscript?.notebook ?? transcribingNotebook ?? recordingNotebook
    }
    private var protectedAudioOrigin: (notebook: UUID, section: UUID)? {
        if let pending = pendingRecording { return (pending.notebook, pending.section) }
        if let pending = pendingTranscript { return (pending.notebook, pending.section) }
        if let startingOrigin { return startingOrigin }
        if recordingID != nil || isFinalizing, let notebook = recordingNotebook, let section = recordingSection {
            return (notebook, section)
        }
        if transcribingClipID != nil, let notebook = transcribingNotebook, let section = transcribingSection {
            return (notebook, section)
        }
        return nil
    }
    var protectedNotebookID: UUID? { protectedAudioOrigin?.notebook }
    var recordingSectionID: UUID? {
        guard let origin = protectedAudioOrigin, store?.notebook?.id == origin.notebook else { return nil }
        return origin.section
    }
    var hasPendingTranscript: Bool { pendingTranscript != nil }
    var isWorking: Bool { isStarting || isFinalizing || isCancellingTranscription || transcribingClipID != nil || pendingTranscript != nil }
    var hasLiveTranscription: Bool { appleRunning || liveWhisperEnabled }
    var liveTranscriptClipID: UUID? { currentClipID }
    var clips: [NNAudioClip] { store?.notebook?.sections.flatMap(\.clips).sorted { $0.created < $1.created } ?? [] }
    func sectionID(for clip: NNAudioClip) -> UUID? {
        store?.notebook?.sections.first(where: { $0.clips.contains(where: { $0.id == clip.id }) })?.id
    }
    private func hasDeleted(_ clip: UUID, notebook: UUID? = nil) -> Bool {
        guard let notebook = notebook ?? store?.notebook?.id else { return false }
        return deletedClips[notebook]?.contains(clip) == true
    }
    func cues(for clip: NNAudioClip) -> [NNInkAudioCue] {
        store?.notebook?.sections.flatMap(\.audioCues).filter { $0.clipID == clip.id } ?? []
    }
    func selectSection(for cue: NNInkAudioCue) {
        if let section = store?.notebook?.sections.first(where: { $0.audioCues.contains(where: { $0.id == cue.id }) }) {
            store?.selectSection(section.id)
        }
    }
    var visibleLiveSegments: [NNTranscriptSegment] {
        // SwiftUI only instantiates a bounded tail while older captions remain
        // in the recording's complete saved transcript.
        Array(liveSegments.suffix(1_500))
    }
    var settings: NNTranscriptionPreferences { store?.preferences.transcription ?? .init() }
    var liveModel: NNWhisperModelID { NNWhisperModelID(rawValue: settings.liveWhisperModel) ?? .base }
    var finalModel: NNWhisperModelID { NNWhisperModelID(rawValue: settings.finalWhisperModel) ?? .small }

    func refreshAvailability() async {
        guard runtimeIsBoundToContext else { return }
        if !whisper.hasStorage {
            do {
                if let directory = try runtime.whisperModelDirectory?() {
                    whisper.provideStorage(directory); speechStorageIssue = nil
                }
            } catch { speechStorageIssue = error.localizedDescription }
        }
        device = NNSpeechDevice.snapshot()
        let language = settings.language
        let availability = await NNAppleSpeechService.availability(language: language)
        guard isActive, language == settings.language else { return }
        appleAvailability = availability
        await whisper.refreshInstalled()
    }

    func modeBlockReason(_ mode: NNTranscriptionMode) -> String? {
        guard mode != .recordOnly else { return nil }
        guard transcriptionSupported else { return "This version of Neo has not enabled local transcription." }
        if mode.usesAppleLive {
            guard let availability = appleAvailability else { return "Checking on-device speech support…" }
            if !availability.supported || !availability.installed { return availability.reasonKey ?? "On-device speech is unavailable." }
        }
        if mode.usesWhisperLive { return whisperBlockReason(liveModel, live: true) }
        if mode.usesWhisperAfterward { return whisperBlockReason(finalModel, live: false) }
        return nil
    }

    func whisperBlockReason(_ model: NNWhisperModelID, live: Bool, requireInstalled: Bool = true) -> String? {
        if !NNWhisperService.isLinked { return NNWhisperError.runtimeUnavailable.messageKey }
        if !whisper.hasStorage { return NNWhisperError.missingStorage.messageKey }
        let snapshot = NNSpeechDevice.snapshot()
        let budget: UInt64 = whisper.loadedModel == model ? 128 * 1_024 * 1_024 : model.initialMemoryBudget
        if let reason = snapshot.whisperBlockReason(requiredAvailableMemory: budget,
                                                    largeModel: model == .largeV3Turbo, live: live) { return reason }
        if requireInstalled && !whisper.isInstalled(model) { return NNWhisperError.notInstalled.messageKey }
        return nil
    }

    func downloadBlockReason(_ model: NNWhisperModelID) -> String? {
        if !NNWhisperService.isLinked { return NNWhisperError.runtimeUnavailable.messageKey }
        if !whisper.hasStorage { return NNWhisperError.missingStorage.messageKey }
        if !downloadSupported { return "This version of Neo has not enabled speech model downloads." }
        let snapshot = NNSpeechDevice.snapshot()
        if !snapshot.supportsWhisperClass { return "Whisper downloads require a device in the 8 GB memory class or higher." }
        if model == .largeV3Turbo, snapshot.physicalMemory < NNSpeechDeviceSnapshot.twelveGBClassMinimum {
            return "This larger model requires a device in the 12 GB memory class or higher."
        }
        return nil
    }

    /// Reached only through the user's Download action beside the model name,
    /// concrete payload size and network/storage information.
    func download(_ model: NNWhisperModelID) {
        guard downloadTask == nil, recordingID == nil, !isWorking else { return }
        if let reason = downloadBlockReason(model) { transcriptionNotice = NNL(reason); return }
        downloadTask = Task { [weak self] in
            guard let self else { return }; defer { self.downloadTask = nil }
            do {
                guard let request = self.runtime.requestModelDownload,
                      try await request(), self.runtime.modelDownloadConsentIsCurrent?() == true,
                      !Task.isCancelled, self.isActive else { return }
                try await self.whisper.download(model: model, consent: true)
            } catch is CancellationError { }
            catch { self.transcriptionNotice = self.localized(error) }
        }
    }

    func installAppleLanguage() {
        guard downloadTask == nil, recordingID == nil, !isWorking else { return }
        let language = settings.language
        downloadTask = Task { [weak self] in
            guard let self else { return }
            self.isInstallingAppleLanguage = true
            defer { self.isInstallingAppleLanguage = false; self.downloadTask = nil }
            do {
                guard let request = self.runtime.requestModelDownload,
                      try await request(), self.runtime.modelDownloadConsentIsCurrent?() == true,
                      !Task.isCancelled, self.isActive else { return }
                try await self.apple.installAssets(language: language)
                await self.refreshAvailability()
            } catch is CancellationError { }
            catch { self.transcriptionNotice = self.localized(error) }
        }
    }

    func cancelDownloads() {
        downloadTask?.cancel()
        if whisper.downloading != nil { whisper.cancel() }
    }
    func remove(_ model: NNWhisperModelID) {
        guard recordingID == nil, !isWorking else { return }
        Task { do { try await whisper.remove(model: model) }
               catch { transcriptionNotice = localized(error) } }
    }

    func start() async {
        guard engine == nil, !isStarting, !isFinalizing, pendingRecordingURL == nil, pendingTranscript == nil,
              postTask == nil, downloadTask == nil, cancellationTask == nil, !whisper.isBusy, isActive,
              runtimeIsBoundToContext,
              let store, let check = runtime.microphoneConsentIsCurrent,
              let section = store.section, let notebookID = store.notebook?.id,
              !store.preferences.readOnly else { return }
        startingOrigin = (notebookID, section.id)
        isStarting = true; defer { startingOrigin = nil; isStarting = false }
        startGeneration &+= 1; let generation = startGeneration
        var choice = settings
        var startingNotice: String?
        var scratch: URL?
        do {
            if choice.mode != .recordOnly {
                await refreshAvailability()
                if let reason = modeBlockReason(choice.mode) {
                    startingNotice = NNL(reason) + " " + NNL("Audio is recording without live captions.")
                    choice.mode = .recordOnly
                }
            }
            let microphoneGranted = try await store.context.request(.microphone)
            guard canStart(generation, notebookID: notebookID, sectionID: section.id) else { return }
            runtime.didRequestMicrophone(granted: microphoneGranted)
            guard microphoneGranted, check() else {
                transcriptionNotice = NNL("Allow microphone access in Neo and system Settings to record audio."); return
            }
            if choice.mode != .recordOnly {
                let legacy = choice.mode.usesAppleLive && appleAvailability?.usesLegacyAuthorization == true
                guard let request = runtime.requestTranscriptionAccess else { return }
                do {
                    let allowed = try await request(legacy)
                    guard canStart(generation, notebookID: notebookID, sectionID: section.id) else { return }
                    if !allowed || runtime.transcriptionConsentIsCurrent?() != true {
                        startingNotice = NNL("Transcription access was not allowed. Audio is recording without live captions.")
                        choice.mode = .recordOnly
                    }
                } catch {
                    startingNotice = localized(error) + " " + NNL("Audio is recording without live captions.")
                    choice.mode = .recordOnly
                }
            }
            stopPlayback(); transcriptionNotice = startingNotice
            liveSegments = []; liveIsProvisional = false
            appleTimelineOffset = 0; applePrefix = []
            sessionID = UUID(); let sessionToken = sessionID
            transcriptionSuppressed = false
            recordingSettings = choice; currentClipID = UUID()
            if choice.mode.usesAppleLive {
                do {
                    try await apple.start(language: choice.language, onUpdate: { [weak self] segments, final in
                        guard let self, self.sessionID == sessionToken else { return }
                        self.liveSegments = segments; self.liveIsProvisional = !final
                    }, onError: { [weak self] error in
                        guard let self, self.sessionID == sessionToken else { return }
                        self.appleRunning = false; self.apple.cancel(); self.transcriptionNotice = self.localized(error)
                    })
                    appleRunning = true
                } catch {
                    // Do not make an ordinary recording depend on ASR startup.
                    appleRunning = false; transcriptionNotice = localized(error)
                }
            }
            guard canStart(generation, notebookID: notebookID, sectionID: section.id), check() else {
                apple.cancel(); appleRunning = false; return
            }
            try store.prepareAudioOriginForCapture(notebookID, sectionID: section.id)
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setActive(true)
            let engine = AVAudioEngine(), input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            let url = try NNTemporaryFiles.write(Data(), extension: "m4a"); scratch = url
            let chunkRoot: URL?
            if choice.mode.usesWhisperLive {
                let marker = try NNTemporaryFiles.write(Data(), extension: "tmp")
                chunkRoot = marker.deletingLastPathComponent(); chunkDirectory = chunkRoot
            } else { chunkRoot = nil }
            let speech = apple
            let writer = try NNAudioCaptureWriter(url: url, format: format, chunkDirectory: chunkRoot,
                // The ingress discards buffers when no speech session exists.
                // Keeping it attached permits Start captions midway through a
                // recording without reopening or interrupting the microphone.
                onPCM: { buffer in speech.append(buffer) },
                onChunk: { [weak self] chunk in
                    // FIFO dispatch makes the final chunk precede finalization below.
                    DispatchQueue.main.async { self?.receive(chunk, session: sessionToken) }
                }, onError: { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self, self.sessionID == sessionToken else { return }
                        if error is NNChunkWriterError {
                            self.liveWhisperEnabled = false
                            self.transcriptionNotice = NNL("Live transcription stopped. Your recording continues.")
                        } else if case NNAudioCaptureError.durationLimitReached = error {
                            self.stopRecording()
                            self.store?.notice = NNL("Recording stopped at the two-hour limit.")
                        } else { self.stopRecording(); self.store?.fail(error, prefix: "Recording stopped.") }
                    }
                })
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in writer.append(buffer) }
            engine.prepare()
            do { try engine.start() }
            catch { input.removeTap(onBus: 0); _ = writer.finish(); throw error }
            self.engine = engine; self.writer = writer; recordingURL = url
            recordingSection = section.id; recordingNotebook = notebookID
            liveWhisperEnabled = choice.mode.usesWhisperLive
            recordingID = currentClipID; elapsed = 0; scratch = nil; startTimer()
        } catch {
            apple.cancel(); appleRunning = false
            if let scratch { NNTemporaryFiles.remove(scratch) }
            removeChunkDirectory(); deactivateSessionIfIdle()
            store.fail(error, prefix: "Recording could not start.")
        }
    }

    private func canStart(_ generation: UInt64, notebookID: UUID, sectionID: UUID) -> Bool {
        !Task.isCancelled && isActive && generation == startGeneration && engine == nil
            && store?.notebook?.id == notebookID && store?.section?.id == sectionID
            && UIApplication.shared.applicationState != .background
    }

    /// Enables system captions without stopping an already-running recorder.
    /// Opening or hiding the sidebar never invokes this function implicitly.
    func enableSystemCaptions() async {
        guard !isEnablingCaptions, !hasLiveTranscription, !isCancellingTranscription,
              recordingID != nil, isActive, let store, !store.preferences.readOnly else { return }
        isEnablingCaptions = true; defer { isEnablingCaptions = false }
        let token = sessionID, clipID = recordingID
        do {
            await refreshAvailability()
            if let reason = modeBlockReason(.liveApple) { transcriptionNotice = NNL(reason); return }
            guard let request = runtime.requestTranscriptionAccess else { return }
            let allowed = try await request(appleAvailability?.usesLegacyAuthorization == true)
            guard allowed, runtime.transcriptionConsentIsCurrent?() == true,
                  sessionID == token, recordingID == clipID, recordingID != nil, !Task.isCancelled else { return }
            applePrefix = liveSegments; appleTimelineOffset = elapsed
            transcriptionSuppressed = false
            recordingSettings.mode = .liveApple
            recordingSettings.language = settings.language
            try await apple.start(language: settings.language, onUpdate: { [weak self] segments, final in
                guard let self, self.sessionID == token, self.recordingID == clipID else { return }
                self.liveSegments = NNTranscriptMerge.appending(segments, offset: self.appleTimelineOffset,
                    duration: self.elapsed, to: self.applePrefix)
                self.liveIsProvisional = !final
            }, onError: { [weak self] error in
                guard let self, self.sessionID == token else { return }
                self.appleRunning = false; self.apple.cancel(); self.transcriptionNotice = self.localized(error)
            })
            guard sessionID == token, recordingID == clipID, recordingID != nil else { apple.cancel(); return }
            appleRunning = true; transcriptionNotice = nil
        } catch { transcriptionNotice = localized(error) }
    }

    func stopRecording() {
        guard let engine, let writer, let id = recordingID, let url = recordingURL,
              let section = recordingSection, let notebook = recordingNotebook else { return }
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        self.engine = nil; self.writer = nil; recordingID = nil; recordingURL = nil
        let duration = writer.finish(); elapsed = duration
        let token = sessionID
        pendingRecordingURL = url
        pendingRecording = .init(id: id, section: section, notebook: notebook, duration: duration,
                                 asset: nil, transcript: transcriptSnapshot(status: transcriptionSuppressed ? .interrupted : .draft),
                                 created: Date().addingTimeInterval(-duration))
        // Audio is durably saved before returning to a host that may close/lock.
        retrySavingRecording()
        isFinalizing = true
        DispatchQueue.main.async { [weak self] in self?.finishTranscript(session: token, clip: id, section: section, notebook: notebook) }
        deactivateSessionIfIdle()
    }

    private func finishTranscript(session token: UUID, clip: UUID, section: UUID, notebook: UUID) {
        guard token == sessionID, !hasDeleted(clip, notebook: notebook) else { return }
        guard isActive, !transcriptionSuppressed else {
            isFinalizing = false
            // Cancellation has already stopped inference; wait for the current
            // reader before deleting its temporary chunks.
            Task { [weak self] in
                guard let self else { return }
                if let task = self.liveTask { await task.value }
                if self.sessionID == token { self.removeChunkDirectory() }
            }
            return
        }
        finalizationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isFinalizing = false; self.finalizationTask = nil; self.removeChunkDirectory() }
            if self.appleRunning {
                do {
                    let segments = try await self.apple.finish()
                    guard token == self.sessionID, self.isActive, !Task.isCancelled,
                          !self.hasDeleted(clip, notebook: notebook) else { return }
                    self.liveSegments = NNTranscriptMerge.appending(segments, offset: self.appleTimelineOffset,
                        duration: self.elapsed, to: self.applePrefix)
                    self.liveIsProvisional = false
                }
                catch {
                    if token == self.sessionID, !self.hasDeleted(clip, notebook: notebook), !(error is CancellationError) {
                        self.transcriptionNotice = self.localized(error)
                    }
                }
            }
            self.appleRunning = false
            if let liveTask = self.liveTask { await liveTask.value }
            self.liveWhisperEnabled = false
            guard token == self.sessionID, self.isActive, !Task.isCancelled,
                  self.runtime.transcriptionConsentIsCurrent?() == true || self.recordingSettings.mode == .recordOnly else { return }
            let shouldRefine = !self.transcriptionSuppressed && self.recordingSettings.mode.usesWhisperAfterward
                && !Task.isCancelled && self.isActive && self.runtime.transcriptionConsentIsCurrent?() == true
                && UIApplication.shared.applicationState == .active
            let status: NNClipTranscript.Status = shouldRefine ? .awaitingRefinement :
                (self.recordingSettings.mode == .liveApple && self.transcriptionNotice == nil ? .complete : .draft)
            if let transcript = self.transcriptSnapshot(status: status) {
                self.updateTranscript(transcript, clip: clip, section: section, notebook: notebook)
            }
            if shouldRefine, let item = self.clip(clip, section: section, notebook: notebook) {
                if !self.launchPostTranscription(item, section: section, notebook: notebook,
                                                 settings: self.recordingSettings, requestConsent: false) {
                    await self.whisper.cancelAndUnload()
                }
            } else {
                await self.whisper.cancelAndUnload()
            }
        }
    }

    @discardableResult func retrySavingRecording() -> Bool {
        guard let url = pendingRecordingURL, var pending = pendingRecording, let store else { return false }
        guard !hasDeleted(pending.id, notebook: pending.notebook) else { return false }
        do {
            let asset = pending.asset ?? "asset-\(UUID().uuidString).m4a"
            // Keep this name across retries, including failures before the first
            // asset write. Never attach it to whichever note happens to be open.
            pending.asset = asset; pendingRecording = pending
            let clip = NNAudioClip(id: pending.id, asset: asset, created: pending.created,
                                   duration: pending.duration, transcript: pending.transcript)
            try store.saveAudioRecording(clip, data: Data(contentsOf: url),
                                         notebookID: pending.notebook, sectionID: pending.section)
            NNTemporaryFiles.remove(url); pendingRecordingURL = nil; pendingRecording = nil
            return true
        } catch { store.fail(error, prefix: "Recording could not be saved."); return false }
    }

    @discardableResult func retrySavingTranscript() -> Bool {
        guard let pending = pendingTranscript, let store else { return false }
        guard !hasDeleted(pending.clip, notebook: pending.notebook) else { pendingTranscript = nil; return false }
        do {
            try store.saveAudioTranscript(pending.transcript, clipID: pending.clip,
                                          notebookID: pending.notebook, sectionID: pending.section)
            pendingTranscript = nil
            transcriptionNotice = NNL("Transcript saved. You can play the audio to check any passage.")
            return true
        } catch {
            if case NNStoreError.missingFile = error { pendingTranscript = nil }
            store.fail(error, prefix: "Transcript could not be saved.")
            return false
        }
    }

    private func receive(_ chunk: NNLiveAudioChunk, session token: UUID) {
        guard token == sessionID, liveWhisperEnabled, isActive,
              runtime.transcriptionConsentIsCurrent?() == true else { try? FileManager.default.removeItem(at: chunk.url); return }
        if let replaced = pendingChunk {
            try? FileManager.default.removeItem(at: replaced.url)
            transcriptionNotice = NNL("Live captions fell behind. Transcribe the saved recording afterward to cover the whole session.")
        }
        pendingChunk = chunk
        guard liveTask == nil else { return }
        liveTask = Task { [weak self] in
            guard let self else { return }; defer { self.liveTask = nil }
            while let next = self.pendingChunk {
                self.pendingChunk = nil
                defer { try? FileManager.default.removeItem(at: next.url) }
                guard !Task.isCancelled, token == self.sessionID, self.liveWhisperEnabled else { break }
                let model = NNWhisperModelID(rawValue: self.recordingSettings.liveWhisperModel) ?? .base
                if let reason = self.whisperBlockReason(model, live: true) {
                    self.transcriptionNotice = NNL(reason); self.liveWhisperEnabled = false; break
                }
                do {
                    let segments = try await self.whisper.transcribeFile(url: next.url, model: model,
                        language: self.recordingSettings.language.hasPrefix("fr") ? "fr" : "en")
                    guard !Task.isCancelled, token == self.sessionID else { break }
                    self.liveSegments = NNTranscriptMerge.appending(segments, offset: next.start, duration: next.end, to: self.liveSegments)
                    self.liveIsProvisional = true
                } catch {
                    if !(error is CancellationError) { self.transcriptionNotice = self.localized(error) }
                    self.liveWhisperEnabled = false; break
                }
            }
        }
    }

    func transcribe(_ clip: NNAudioClip) {
        guard recordingID == nil, !isWorking, pendingRecording == nil, pendingTranscript == nil, !hasDeleted(clip.id),
              let section = sectionID(for: clip), let notebook = store?.notebook?.id else { return }
        launchPostTranscription(clip, section: section, notebook: notebook, settings: settings, requestConsent: true)
    }

    @discardableResult private func launchPostTranscription(_ clip: NNAudioClip, section: UUID, notebook: UUID,
                                         settings choice: NNTranscriptionPreferences, requestConsent: Bool) -> Bool {
        guard postTask == nil, pendingRecording == nil, pendingTranscript == nil,
              isActive, transcriptionSupported, !hasDeleted(clip.id, notebook: notebook) else { return false }
        let model = NNWhisperModelID(rawValue: choice.finalWhisperModel) ?? .small
        if let reason = whisperBlockReason(model, live: false) { transcriptionNotice = NNL(reason); return false }
        transcriptionGeneration = UUID(); let generation = transcriptionGeneration
        transcribingNotebook = notebook; transcribingSection = section
        transcribingClipID = clip.id; transcriptionProgress = 0
        postTask = Task { [weak self] in
            guard let self else { return }
            var temporary: URL?
            defer {
                if let temporary { NNTemporaryFiles.remove(temporary) }
                if self.transcriptionGeneration == generation {
                    self.transcribingClipID = nil; self.postTask = nil
                    self.transcribingNotebook = nil; self.transcribingSection = nil
                }
            }
            do {
                if requestConsent {
                    guard let request = self.runtime.requestTranscriptionAccess else { return }
                    let allowed = try await request(false)
                    guard !Task.isCancelled, generation == self.transcriptionGeneration else { return }
                    if !allowed {
                        self.transcriptionNotice = NNL("Transcription access was not allowed. Your recording is retained."); return
                    }
                }
                guard !Task.isCancelled, generation == self.transcriptionGeneration,
                      self.runtime.transcriptionConsentIsCurrent?() == true,
                      !self.hasDeleted(clip.id, notebook: notebook), let store = self.store else { return }
                let original = try store.audioOriginClip(clip.id, notebookID: notebook, sectionID: section)
                let url = try NNTemporaryFiles.write(store.assetData(original.asset), extension: "m4a"); temporary = url
                let segments = try await self.whisper.transcribeFile(url: url, model: model,
                    language: choice.language.hasPrefix("fr") ? "fr" : "en", progress: { [weak self] value in
                        guard let self, self.transcriptionGeneration == generation else { return }
                        self.transcriptionProgress = value
                    })
                guard !Task.isCancelled, generation == self.transcriptionGeneration,
                      self.isActive, self.runtime.transcriptionConsentIsCurrent?() == true else { return }
                let bounded = NNTranscriptMerge.appending(segments, offset: 0, duration: clip.duration, to: [])
                let transcript = NNClipTranscript(language: choice.language, engine: "WhisperKit", model: model.rawValue,
                    segments: bounded, originalSegments: clip.transcript?.originalSegments ?? clip.transcript?.segments, status: .complete)
                if self.updateTranscript(transcript, clip: clip.id, section: section, notebook: notebook) {
                    self.transcriptionNotice = NNL("Transcript saved. You can play the audio to check any passage.")
                }
            } catch is CancellationError { }
            catch { self.transcriptionNotice = self.localized(error) }
            await self.whisper.cancelAndUnload()
        }
        return true
    }

    func cancelTranscription() {
        transcriptionSuppressed = true
        startGeneration &+= 1
        apple.cancel(); appleRunning = false; liveWhisperEnabled = false
        liveTask?.cancel(); postTask?.cancel(); finalizationTask?.cancel()
        // Download consent and inference consent are separate.
        if whisper.isTranscribing { whisper.cancel() }
        if let chunk = pendingChunk { try? FileManager.default.removeItem(at: chunk.url); pendingChunk = nil }
        guard cancellationTask == nil else { return }
        transcriptionGeneration = UUID(); let generation = transcriptionGeneration
        isCancellingTranscription = true
        cancellationTask = Task { [weak self] in
            guard let self else { return }
            if let task = self.liveTask { await task.value }
            if let task = self.postTask { await task.value }
            if let task = self.finalizationTask { await task.value }
            if self.whisper.downloading == nil { await self.whisper.cancelAndUnload() }
            guard self.transcriptionGeneration == generation else { return }
            self.postTask = nil; self.transcribingClipID = nil
            self.transcribingNotebook = nil; self.transcribingSection = nil
            self.isCancellingTranscription = false; self.cancellationTask = nil
        }
        liveIsProvisional = true
        if currentClipID != nil { transcriptionNotice = NNL("Transcription stopped. Your audio and existing transcript are retained.") }
    }

    private func transcriptSnapshot(status: NNClipTranscript.Status) -> NNClipTranscript? {
        guard recordingSettings.mode != .recordOnly else { return nil }
        return NNClipTranscript(language: recordingSettings.language,
            engine: recordingSettings.mode.usesAppleLive ? "Apple on-device speech" : "WhisperKit",
            model: recordingSettings.mode.usesWhisperLive ? recordingSettings.liveWhisperModel : nil,
            segments: liveSegments.filter(\.isValid), originalSegments: nil, status: status)
    }
    @discardableResult private func updateTranscript(_ transcript: NNClipTranscript, clip: UUID, section: UUID, notebook: UUID) -> Bool {
        guard transcript.isValid, isActive, !hasDeleted(clip, notebook: notebook) else { return false }
        if pendingRecording?.id == clip, pendingRecording?.notebook == notebook {
            pendingRecording?.transcript = transcript
            return false // The full transcript travels with the audio-save retry.
        }
        guard let store else { return false }
        do {
            try store.saveAudioTranscript(transcript, clipID: clip, notebookID: notebook, sectionID: section)
            if pendingTranscript?.clip == clip, pendingTranscript?.notebook == notebook { pendingTranscript = nil }
            return true
        } catch {
            // Missing/deleted destinations never become new notes or clips.
            // Recoverable storage errors retain one bounded result for retry.
            if case NNStoreError.missingFile = error {
                if pendingTranscript?.clip == clip, pendingTranscript?.notebook == notebook { pendingTranscript = nil }
            } else {
                pendingTranscript = .init(clip: clip, section: section, notebook: notebook, transcript: transcript)
            }
            store.fail(error, prefix: "Transcript could not be saved.")
            return false
        }
    }
    private func clip(_ id: UUID, section: UUID, notebook: UUID) -> NNAudioClip? {
        try? store?.audioOriginClip(id, notebookID: notebook, sectionID: section)
    }
    private func checkResourcePressure() {
        device = NNSpeechDevice.snapshot()
        if device.heat == .serious || device.heat == .critical {
            cancelTranscription()
            transcriptionNotice = NNL("Transcription paused while the device cools. Your recording continues.")
        }
    }
    private func localized(_ error: Error) -> String {
        if let error = error as? NNWhisperError { return NNL(error.messageKey) }
        if let error = error as? NNAppleSpeechError { return NNL(error.messageKey) }
        if let error = error as? NNAudioCaptureError { return NNL(error.messageKey) }
        return error.localizedDescription
    }

    func play(_ clip: NNAudioClip, at seconds: Double = 0) {
        guard engine == nil, !isStarting, !hasDeleted(clip.id), sectionID(for: clip) != nil,
              let store, let notebook = store.notebook?.id else { return }
        stopPlayback()
        do {
            let url = try NNTemporaryFiles.write(store.assetData(clip.asset), extension: "m4a")
            let player = try AVAudioPlayer(contentsOf: url)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default); try session.setActive(true)
            player.delegate = self; player.enableRate = true; player.rate = playbackRate
            player.currentTime = max(0, min(seconds, player.duration))
            guard player.play() else { NNTemporaryFiles.remove(url); throw NNStoreError.invalidDocument }
            self.player = player; playingURL = url; playingNotebook = notebook; playingID = clip.id; startTimer()
        } catch { store.fail(error, prefix: "Audio could not be played.") }
    }
    func seekPlayback(by seconds: Double) {
        guard seconds.isFinite, let player else { return }
        player.currentTime = max(0, min(player.duration, player.currentTime + seconds))
        playbackTime = player.currentTime
    }
    func setPlaybackRate(_ rate: Float) {
        guard rate.isFinite else { return }
        playbackRate = min(2, max(0.5, rate)); player?.rate = playbackRate
    }

    func rename(_ clip: NNAudioClip, to name: String) {
        guard let store, !store.preferences.readOnly, !hasDeleted(clip.id) else { return }
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        store.edit { note in
            if let section = note.sections.firstIndex(where: { $0.clips.contains(where: { $0.id == clip.id }) }),
               let index = note.sections[section].clips.firstIndex(where: { $0.id == clip.id }) {
                note.sections[section].clips[index].displayName = title.isEmpty ? nil : title
            }
        }
        _ = store.flush()
    }

    /// A permanent deletion checkpoint: no Undo entry can resurrect a removed
    /// payload, and stale recognizer callbacks are rejected before any write.
    func delete(_ clip: NNAudioClip) {
        guard let store, !store.preferences.readOnly, let section = sectionID(for: clip),
              let notebook = store.notebook?.id else { return }
        deletedClips[notebook, default: []].insert(clip.id)
        let isCurrentCapture = currentClipID == clip.id && recordingNotebook == notebook
        let isCurrentTranscription = transcribingClipID == clip.id && transcribingNotebook == notebook
        if playingID == clip.id, playingNotebook == notebook { stopPlayback() }
        if (isCurrentCapture && (recordingID != nil || isFinalizing || pendingRecording?.id == clip.id)) || isCurrentTranscription {
            cancelTranscription()
        }
        if isCurrentCapture {
            sessionID = UUID(); currentClipID = nil
            liveSegments = []; applePrefix = []; liveIsProvisional = false
            isFinalizing = false
        }
        if pendingRecording?.id == clip.id, pendingRecording?.notebook == notebook {
            if let url = pendingRecordingURL { NNTemporaryFiles.remove(url) }
            pendingRecordingURL = nil; pendingRecording = nil
        }
        if pendingTranscript?.clip == clip.id, pendingTranscript?.notebook == notebook { pendingTranscript = nil }
        do {
            if let asset = try store.purgeRecordingReferences(clip.id, sectionID: section) {
                if let remove = runtime.removeStoredAsset { try remove(asset) }
                else { try store.context.storage.writeData(Data(), named: asset) }
            }
            transcriptionNotice = NNL("Recording deleted.")
        } catch {
            // If the notebook still contains it, deletion did not commit and
            // playback/retry must remain possible. Cancelled jobs stay cancelled.
            if sectionID(for: clip) != nil { deletedClips[notebook]?.remove(clip.id) }
            store.fail(error, prefix: "Recording could not be deleted.")
        }
    }
    func stopPlayback() {
        player?.stop(); player = nil; playingID = nil; playingNotebook = nil; playbackTime = 0
        if let playingURL { NNTemporaryFiles.remove(playingURL) }; playingURL = nil
        deactivateSessionIfIdle()
    }
    func stopAll(cancelPending: Bool = true) {
        if cancelPending { startGeneration &+= 1; cancelTranscription(); cancelDownloads() }
        stopRecording(); stopPlayback(); timer?.cancel(); timer = nil
    }
    func shutdown() {
        isActive = false; stopAll()
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
        if let microphoneObserver { runtime.removeMicrophoneObserver(microphoneObserver) }; microphoneObserver = nil
        if let speechObserver { runtime.removeTranscriptionObserver(speechObserver) }; speechObserver = nil
        if let downloadObserver { runtime.removeModelDownloadObserver(downloadObserver) }; downloadObserver = nil
    }
    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self else { return }
                if let writer = self.writer {
                    self.elapsed = writer.duration
                    if self.runtime.microphoneConsentIsCurrent?() != true || self.elapsed >= 7_200 || self.engine?.isRunning != true {
                        self.stopRecording()
                    }
                    if self.recordingSettings.mode != .recordOnly, self.runtime.transcriptionConsentIsCurrent?() != true {
                        self.cancelTranscription()
                    }
                }
                self.playbackTime = self.player?.currentTime ?? 0
                if self.engine == nil && self.player == nil { return }
            }
        }
    }
    private func deactivateSessionIfIdle() {
        if engine == nil && player == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    private func removeChunkDirectory() {
        if let chunk = pendingChunk { try? FileManager.default.removeItem(at: chunk.url); pendingChunk = nil }
        if let chunkDirectory { NNTemporaryFiles.remove(chunkDirectory.appendingPathComponent("marker.tmp")) }
        chunkDirectory = nil
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == identity else { return }
            self.stopPlayback()
        }
    }
}


// MARK: - SOURCE: NNForms.swift

import SwiftUI
import UIKit
import PDFKit

@MainActor private struct NNPencilSqueezeSettings: View {
    @ObservedObject var store: NNStore
    var body: some View {
        Section {
            NeoPicker(NNL("Squeeze Action"), selection: $store.preferences.squeezeAction) {
                ForEach(NNPencilSqueezeAction.allCases) { action in
                    Text(NNL(action.label)).tag(action)
                }
            }
        } header: { Text(NNL("Apple Pencil Pro")) } footer: {
            Text(NNL("Squeeze to switch to the eraser; squeeze again to restore your previous tool. Enable squeeze in iPad Settings if it is turned off."))
        }
    }
}

@MainActor struct NNToolsSheet: View {
    @ObservedObject var store: NNStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NeoNavigationStack {
            NeoForm {
                Section(NNL("Drawing tools")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 95))], spacing: 12) {
                        ForEach(NNTool.allCases) { tool in
                            Button {
                                store.selectTool(tool)
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: tool.symbol).font(.title2)
                                    Text(NNL(tool.label)).font(.caption).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity, minHeight: 72)
                                    .background(store.preferences.tool == tool ? Color.accentColor.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                            }.foregroundStyle(store.preferences.tool == tool ? Color.accentColor : Color.primary)
                                .accessibilityAddTraits(store.preferences.tool == tool ? .isSelected : [])
                        }
                    }.padding(.vertical, 8)
                }
                Section(NNL("Style")) {
                    NeoColorPicker(NNL("Ink color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: store.preferences.colorHex)) }, set: { store.preferences.colorHex = UIColor($0).nnHex }), supportsOpacity: false)
                    LabeledContent(NNL("Width")) { Text(store.preferences.width, format: .number.precision(.fractionLength(1))).monospacedDigit() }
                    NeoSlider(value: $store.preferences.width, in: 0.5...30, step: 0.5).accessibilityLabel(NNL("Pen width"))
                    LabeledContent(NNL("Opacity")) { Text(store.preferences.opacity, format: .percent) }
                    NeoSlider(value: $store.preferences.opacity, in: 0.1...1, step: 0.05).accessibilityLabel(NNL("Ink opacity"))
                    NeoToggle(NNL("Ruler"), isOn: $store.preferences.ruler)
                }
                Section {
                    NeoToggle(NNL("Draw with a finger"), isOn: $store.preferences.fingerDrawing)
                } footer: { Text(NNL("When finger drawing is off, use your finger to pan and Apple Pencil to write. The hand tool always navigates.")) }
                NNPencilSqueezeSettings(store: store)
                NNInkCleanupSection(store: store)
                Section {
                    NeoPicker(NNL("Toolbar position"), selection: $store.preferences.dock) {
                        ForEach(NNDock.allCases, id: \.self) { option in Text(NNL(option.label)).tag(option) }
                    }
                } footer: { Text(NNL("On iPhone Duo, a side toolbar leaves more space to write. Automatic placement respects reported fold and camera regions.")) }
            }
            .neoNavigationTitle(NNL("Tools and styles"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
            .onDisappear { store.savePreferences() }
        }
    }
}

@MainActor struct NNSettingsSheet: View {
    @ObservedObject var store: NNStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NeoNavigationStack {
            NeoForm {
                Section(NNL("Notebook")) {
                    NeoToggle(NNL("Read-only mode"), isOn: $store.preferences.readOnly)
                    NeoToggle(NNL("Favorite"), isOn: Binding(get: { store.notebook?.favorite ?? false }, set: { value in store.edit { $0.favorite = value } }))
                    NeoPicker(NNL("Folder"), selection: Binding<UUID?>(get: { store.notebook?.folderID }, set: { value in store.edit { $0.folderID = value } })) {
                        Text(NNL("No folder")).tag(nil as UUID?)
                        ForEach(store.library.folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
                    }
                    NeoColorPicker(NNL("Cover color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: store.notebook?.tint ?? "6863D9")) }, set: { value in store.edit { $0.tint = UIColor(value).nnHex } }), supportsOpacity: false)
                }
                Section {
                    NeoToggle(NNL("Full-screen canvas"), isOn: $store.preferences.immersiveCanvas)
                } header: { Text(NNL("Workspace")) } footer: {
                    Text(NNL("Keep compact controls above the canvas. Tap Exit full screen to restore Neo navigation. Collapse the drawing toolbar to leave more room for your notes."))
                }
                NNPencilSqueezeSettings(store: store)
                NNInkCleanupSection(store: store)
                Section(NNL("Paper")) {
                    NeoPicker(NNL("Layout"), selection: Binding(get: { store.section?.layout ?? .canvas }, set: { value in store.editSection { $0.layout = value } })) {
                        Text(NNL("Borderless canvas")).tag(NNLayout.canvas)
                        Text(NNL("Pages")).tag(NNLayout.pages)
                    }
                    NeoPicker(NNL("Pattern"), selection: Binding(get: { store.section?.paper ?? .blank }, set: { value in store.editSection { $0.paper = value } })) {
                        ForEach(NNPaper.allCases, id: \.self) { paper in Text(NNL(paper.label)).tag(paper) }
                    }
                    NeoColorPicker(NNL("Paper color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: store.section?.paperHex ?? "FFFEFA")) }, set: { value in store.editSection { $0.paperHex = UIColor(value).nnHex } }), supportsOpacity: false)
                }.disabled(store.preferences.readOnly)
                Section {
                    NeoToggle(NNL("Automatic handwritten calculations"), isOn: Binding(get: { store.section?.automaticMath ?? true }, set: { value in
                        store.editSection { s in s.automaticMath = value; if !value { s.cards.removeAll { $0.automatic } } }
                    }))
                    NeoPicker(NNL("Angles"), selection: Binding(get: { store.section?.angleMode ?? .radians }, set: { value in store.editSection { $0.angleMode = value } })) {
                        Text(NNL("Radians")).tag(NNAngleMode.radians)
                        Text(NNL("Degrees")).tag(NNAngleMode.degrees)
                    }
                } header: { Text(NNL("Calculations")) } footer: {
                    Text(NNL("Write an expression followed by =. Its answer appears beside your handwriting. Use the hand tool to correct a result. Variables are shared within this section."))
                }.disabled(store.preferences.readOnly)
                Section(NNL("How to use your canvas")) {
                    Text(NNL("Pinch to zoom. Tap the origin button if you get lost. Save a bookmark to return to any view."))
                    Text(NNL("Use the hand tool to select an object. Tap it again to edit. Unlock a PDF page in its object settings before moving it."))
                    Text(NNL("The canvas has no page edge. Its supported zoom range is 1/4096× to 4096×; numerical precision is finite."))
                    Text(NNL("Calculations use real numbers. Stacked fractions, matrices, symbolic algebra, units and currencies are not supported."))
                    Text(NNL("Everything stays on this device and in the active Neo account. Export an editable notebook to keep an independent backup."))
                }.font(.footnote).foregroundStyle(.secondary)
            }
            .neoNavigationTitle(NNL("Notebook settings"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
            .onDisappear { store.savePreferences() }
        }
    }
}

@MainActor private struct NNInkCleanupSection: View {
    @ObservedObject var store: NNStore
    var body: some View {
        Section {
            NeoPicker(NNL("Handwriting cleanup"), selection: $store.preferences.cleanupMode) {
                Text(NNL("Off")).tag(NNInkCleanupMode.off)
                Text(NNL("Gentle")).tag(NNInkCleanupMode.gentle)
                Text(NNL("Steady")).tag(NNInkCleanupMode.steady)
            }.disabled(!NNPencilInkCleanup.isSupportedRuntime || store.preferences.readOnly)
            if !NNPencilInkCleanup.isSupportedRuntime {
                Text(NNL("Handwriting cleanup is unavailable in this version of Neo on your system."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text(NNL("Handwriting")) } footer: {
            Text(NNL("Smooths small wobbles after the Pencil lifts while preserving your handwriting. Applies only to new freehand strokes."))
        }
    }
}

@MainActor struct NNSectionsSheet: View {
    @ObservedObject var store: NNStore
    var beforeSwitch: () -> Bool
    var protectedSectionID: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: UUID?
    @State private var draft = ""
    var body: some View {
        NeoNavigationStack {
            NeoList {
                ForEach(store.notebook?.sections ?? []) { section in
                    Button {
                        if beforeSwitch() { store.selectSection(section.id); dismiss() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: section.layout == .canvas ? "infinity" : "doc")
                            VStack(alignment: .leading) {
                                Text(section.title).foregroundStyle(.primary)
                                Text(String(format: NNL("%d objects · %d strokes"), section.cards.count, section.ink.records.count)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.section?.id == section.id { Image(systemName: "checkmark") }
                        }.padding(.vertical, 5)
                    }.neoContextMenu {
                        Button(NNL("Rename"), systemImage: "pencil") { draft = section.title; renaming = section.id }.disabled(store.preferences.readOnly)
                        Button(NNL("Delete section"), systemImage: "trash", role: .destructive) {
                            if beforeSwitch() { store.deleteSection(section.id) }
                        }.disabled((store.notebook?.sections.count ?? 0) <= 1 || store.preferences.readOnly || protectedSectionID == section.id)
                    }
                }
                if !store.preferences.readOnly {
                    Button(NNL("Add section"), systemImage: "plus") { if beforeSwitch() { store.addSection(); dismiss() } }
                }
            }
            .neoNavigationTitle(NNL("Sections"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
            .neoAlert(NNL("Rename section"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(NNL("Title"), text: $draft)
                Button(NNL("Cancel"), role: .cancel) { renaming = nil }
                Button(NNL("Save")) {
                    if let id = renaming, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.edit { n in if let i = n.sections.firstIndex(where: { $0.id == id }) { n.sections[i].title = String(draft.prefix(200)) } }
                    }
                    renaming = nil
                }
            }
        }
    }
}

@MainActor struct NNCardEditor: View {
    @State var card: NNCard
    var isExisting: Bool
    var section: NNSection?
    var save: (NNCard) -> Void
    var delete: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var confirmDelete = false
    private var results: [NNMathLineResult] {
        var s = section ?? NNSection(title: "")
        if let i = s.cards.firstIndex(where: { $0.id == card.id }) { s.cards[i] = card }
        else { s.cards.append(card) }
        return NNMathPresentation(section: s).byCard[card.id] ?? []
    }
    var body: some View {
        NeoNavigationStack {
            NeoForm {
                if card.kind == .text || card.kind == .math {
                    Section(NNL(card.kind == .math ? "Expression" : "Text")) {
                        TextEditor(text: $card.text).frame(minHeight: 160).font(card.kind == .math ? .system(.body, design: .monospaced) : .body)
                            .autocorrectionDisabled(card.kind == .math).textInputAutocapitalization(card.kind == .math ? .never : .sentences)
                            .accessibilityLabel(NNL(card.kind == .math ? "Expression" : "Text"))
                        if card.automatic { Text(NNL("This expression was read from your handwriting. Check the symbols before relying on the result.")).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if !results.isEmpty {
                        Section(NNL("Live results")) {
                            ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(result.source).font(.subheadline.monospaced())
                                    if let value = result.value { Text(NNMathEngine.format(value, locale: locale)).font(.title3.monospaced().weight(.semibold)).foregroundStyle(.tint).textSelection(.enabled) }
                                    else if let error = result.error { Text(NNL(error.messageKey) + (error.detail.map { " (\($0))" } ?? "")).foregroundStyle(.red).font(.footnote) }
                                }
                            }
                        }
                    }
                    if card.kind == .math {
                        Section(NNL("Examples")) {
                            Text("price = 18\nhours = 22\nprice * hours =\nln(e^2) =\nsin(pi/2) =").font(.footnote.monospaced()).textSelection(.enabled)
                            Text(NNL("Use ^ for powers, / for fractions, and semicolons between function arguments: max(1,5; 2,5). Both decimal commas and points work. A percentage always means division by 100."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section(NNL("Text style")) {
                        NeoToggle(NNL("Bold"), isOn: $card.isBold)
                        NeoColorPicker(NNL("Text color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: card.colorHex)) }, set: { card.colorHex = UIColor($0).nnHex }), supportsOpacity: false)
                        fontSizeControl
                    }
                }
                Section(NNL("Object")) {
                    NeoToggle(NNL("Lock position"), isOn: $card.isLocked)
                    if card.kind != .pdf && card.kind != .image {
                        NeoColorPicker(NNL("Background color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: card.backgroundHex)) }, set: { card.backgroundHex = UIColor($0).nnHex }), supportsOpacity: false)
                    }
                    dimensionControl(NNL("Width"), value: $card.rect.width)
                    dimensionControl(NNL("Height"), value: $card.rect.height)
                    if card.kind == .tape { NeoToggle(NNL("Revealed"), isOn: $card.isRevealed) }
                    if card.kind == .pdf { Text(String(format: NNL("PDF page %d"), card.pdfPage + 1)).foregroundStyle(.secondary) }
                }
                if isExisting {
                    Section { Button(NNL("Delete object"), role: .destructive) { confirmDelete = true } }
                }
            }
            .neoNavigationTitle(NNL(card.kind == .math ? "Calculation" : "Edit object"))
            .neoToolbar {
                NeoToolbarItem(placement: .cancellationAction) { Button(NNL("Cancel")) { dismiss() } }
                NeoToolbarItem(placement: .confirmationAction) {
                    Button(NNL("Save")) { save(card); dismiss() }
                        .disabled(!card.rect.isValid || card.text.utf8.count > 4 * 1024 * 1024 || !card.fontSize.isFinite || card.fontSize <= 0)
                }
            }
            .neoConfirmationDialog(NNL("Delete this object?"), isPresented: $confirmDelete) {
                Button(NNL("Delete"), role: .destructive) { delete(card.id); dismiss() }
                Button(NNL("Cancel"), role: .cancel) { }
            } message: { Text(NNL("You can undo this action.")) }
        }
    }
    private var fontSizeControl: some View {
        HStack {
            Text(NNL("Text size")); Spacer()
            Button { card.fontSize = max(0.0001, card.fontSize / 1.15) } label: { Image(systemName: "textformat.size.smaller").frame(width: 44, height: 44) }.accessibilityLabel(NNL("Smaller text"))
            Button { card.fontSize = min(1e6, card.fontSize * 1.15) } label: { Image(systemName: "textformat.size.larger").frame(width: 44, height: 44) }.accessibilityLabel(NNL("Larger text"))
        }
    }
    private func dimensionControl(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label); Spacer()
            Button { value.wrappedValue = max(0.0001, value.wrappedValue / 1.2) } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }.accessibilityLabel(NNL("Decrease") + " " + label)
            Text(value.wrappedValue, format: .number.precision(.significantDigits(3))).font(.caption.monospacedDigit()).frame(minWidth: 52)
            Button { value.wrappedValue = min(1e12, value.wrappedValue * 1.2) } label: { Image(systemName: "plus.circle").frame(width: 44, height: 44) }.accessibilityLabel(NNL("Increase") + " " + label)
        }
    }
}

@MainActor struct NNBookmarksSheet: View {
    @ObservedObject var store: NNStore
    var jump: (NNViewport) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    var body: some View {
        NeoNavigationStack {
            NeoList {
                Section(NNL("Save this view")) {
                    TextField(NNL("Bookmark name"), text: $name)
                    Button(NNL("Add bookmark"), systemImage: "bookmark.badge.plus") {
                        guard let s = store.section else { return }
                        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.editSection { $0.bookmarks.append(NNBookmark(name: title.isEmpty ? NNL("Saved view") : String(title.prefix(100)), viewport: s.ink.viewport)) }; name = ""
                    }.disabled(store.preferences.readOnly)
                }
                Section(NNL("Bookmarks")) {
                    ForEach(store.section?.bookmarks ?? []) { bookmark in
                        Button { jump(bookmark.viewport) } label: { Label(bookmark.name, systemImage: "bookmark") }
                    }.onDelete { offsets in if !store.preferences.readOnly { store.editSection { $0.bookmarks.remove(atOffsets: offsets) } } }
                }
            }
            .neoNavigationTitle(NNL("Bookmarks"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
        }
    }
}

private struct NNFindResult: Identifiable {
    var id: UUID { card.id }; var card: NNCard; var preview: String
}
@MainActor struct NNFindSheet: View {
    @ObservedObject var store: NNStore
    var jump: (NNCard) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [NNFindResult] = []
    @State private var searching = false
    var body: some View {
        NeoNavigationStack {
            NeoList {
                if searching { ProgressView(NNL("Searching…")) }
                ForEach(results) { result in
                    Button { jump(result.card) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(NNL(result.card.kind == .pdf ? "PDF text" : result.card.kind == .math ? "Calculation" : "Text"), systemImage: result.card.kind == .pdf ? "doc" : "text.alignleft").font(.caption).foregroundStyle(.secondary)
                            Text(result.preview).lineLimit(4).foregroundStyle(.primary)
                        }.padding(.vertical, 4)
                    }
                }
                if results.isEmpty && !searching { Text(NNL(query.isEmpty ? "Find text and PDF content in this section." : "No matching content.")).foregroundStyle(.secondary) }
                Section(NNL("Content list")) {
                    ForEach(store.section?.cards ?? []) { card in
                        Button { jump(card) } label: {
                            Label(card.text.isEmpty ? NNL(card.kind == .pdf ? "PDF page" : card.kind == .image ? "Image" : "Study tape") : String(card.text.prefix(80)), systemImage: card.kind == .pdf ? "doc" : "square.on.square")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                NeoSearchField(text: $query, prompt: NNL("Search text or PDF content"))
                    .padding(12).background(NNTheme.background)
            }
            .neoNavigationTitle(NNL("Find in section"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
            .task(id: query) {
                results = []
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !needle.isEmpty, let section = store.section else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                searching = true; defer { searching = false }
                var matches: [NNFindResult] = []
                for (index, card) in section.cards.enumerated() {
                    if Task.isCancelled { return }
                    var text = card.text
                    if card.kind == .pdf, let asset = card.asset { text = store.assetCache.pdf(asset)?.page(at: card.pdfPage)?.string ?? "" }
                    if let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
                        let start = text.index(range.lowerBound, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
                        let end = text.index(range.upperBound, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
                        matches.append(NNFindResult(card: card, preview: String(text[start..<end])))
                    }
                    if matches.count >= 200 { break }
                    if index % 12 == 0 { await Task.yield() }
                }
                if !Task.isCancelled { results = matches }
            }
        }
    }
}


enum NNTime {
    static func format(_ seconds: Double) -> String {
        let value = Int(max(0, min(seconds.isFinite ? seconds : 0, 1e7)))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
extension NNPaper {
    var label: String { switch self { case .blank: return "Blank"; case .ruled: return "Ruled"; case .grid: return "Grid"; case .dots: return "Dots" } }
}
extension NNDock {
    var label: String { switch self { case .automatic: return "Automatic"; case .leading: return "Left side"; case .trailing: return "Right side"; case .top: return "Top" } }
}


// MARK: - SOURCE: NNTranscriptionViews.swift

import SwiftUI

/// A foreground-session panel available in a notebook or the Library. Its
/// visibility never controls capture, inference, or the recording destination.
@MainActor struct NNAudioSidebar: View {
    @ObservedObject var store: NNStore
    @ObservedObject var audio: NNAudioController
    var jump: (NNViewport) -> Void
    var close: () -> Void
    @State private var tab = 0
    @State private var followsLive = true
    @State private var showOptions = false
    @State private var selectedClip: UUID?
    @State private var renamingClip: UUID?
    @State private var nameDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: close) { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel(NNL("Collapse transcript sidebar"))
                Text(NNL(tab == 0 ? "Live transcript" : "Recordings")).font(.headline)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Button { showOptions = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                    .accessibilityLabel(NNL("Transcription settings"))
            }.padding(.horizontal, 6).padding(.top, 8)
            NeoPicker(NNL("Audio view"), selection: $tab) {
                Text(NNL("Live")).tag(0)
                Text(NNL("Recordings")).tag(1)
            }.neoPickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 12)
            recordingBar
            if let notice = audio.transcriptionNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
            }
            Divider()
            if tab == 0 { transcript } else { recordings }
        }
        .background(Color(uiColor: .systemBackground))
        .neoSheet(isPresented: $showOptions) {
            NNAudioWorkspaceSheet(store: store, audio: audio, jump: jump)
                .presentationDetents([.medium, .large])
        }
        .task { await audio.refreshAvailability() }
        .onChange(of: audio.recordingID) { _, newValue in
            if newValue != nil { tab = 0; followsLive = true }
        }
        // Deliberately no onDisappear stop/cancel hook here.
    }

    private var recordingBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if audio.recordingID != nil {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text(NNTime.format(audio.elapsed)).monospacedDigit().font(.subheadline.weight(.medium))
                    Spacer(minLength: 6)
                    Button(NNL("Stop"), systemImage: "stop.fill") { audio.stopRecording() }
                        .buttonStyle(NeoControlStyle()).tint(.red)
                } else {
                    Button {
                        Task { await audio.start() }
                    } label: {
                        Label(NNL("Record"), systemImage: "mic.fill").frame(maxWidth: .infinity, minHeight: 28)
                    }.buttonStyle(NeoControlStyle(emphasis: .primary))
                        .disabled(store.notebook == nil || store.preferences.readOnly || audio.isWorking || audio.pendingRecordingURL != nil || !audio.supported)
                    if audio.isStarting || audio.isFinalizing { ProgressView().controlSize(.small) }
                }
            }
            if audio.recordingID != nil {
                if audio.hasLiveTranscription {
                    HStack {
                        Label(NNL("Listening"), systemImage: "waveform").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(NNL("Pause captions")) { audio.cancelTranscription() }.font(.caption)
                    }
                } else {
                    Button(NNL("Start live captions"), systemImage: "text.bubble") {
                        Task { await audio.enableSystemCaptions() }
                    }.font(.subheadline).disabled(audio.isEnablingCaptions || audio.isCancellingTranscription)
                }
            } else {
                Text(NNL(audio.settings.mode.titleKey)).font(.caption).foregroundStyle(.secondary)
            }
            if let url = audio.pendingRecordingURL {
                HStack {
                    Button(NNL("Retry saving")) { audio.retrySavingRecording() }
                    Spacer()
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel(NNL("Export recording"))
                }.font(.caption)
            }
            if audio.hasPendingTranscript {
                Button(NNL("Retry saving")) { audio.retrySavingTranscript() }.font(.caption)
            }
            if audio.transcribingClipID != nil {
                ProgressView(NNL("Transcribing on this device…"), value: audio.transcriptionProgress).font(.caption)
            }
        }.padding(.horizontal, 16).padding(.bottom, 12)
    }

    private var transcript: some View {
        VStack(spacing: 0) {
            if audio.liveSegments.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "waveform").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                    Text(NNL(audio.recordingID != nil && audio.hasLiveTranscription ? "Listening…" : "Live captions stay with your note."))
                        .font(.headline).multilineTextAlignment(.center)
                    Text(NNL("Choose a transcription mode in settings, or start system captions during a recording. You can collapse this sidebar and keep writing."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if audio.recordingID == nil {
                        Button(NNL("Use system live captions")) {
                            store.preferences.transcription.mode = .liveApple
                            store.preferences.transcription.acknowledgedLiveBatteryCost = true
                            store.savePreferences()
                        }.buttonStyle(NeoControlStyle())
                        Text(NNL("Live transcription uses more battery.")).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            if audio.liveSegments.count > 1_500 {
                                Text(NNL("Older captions are available in the saved recording.")).font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(audio.visibleLiveSegments) { segment in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(NNTime.format(segment.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(segment.text).font(.body).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            Color.clear.frame(height: 1).id("liveEnd")
                        }.padding(18)
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in followsLive = false })
                    .onAppear { if followsLive { proxy.scrollTo("liveEnd", anchor: .bottom) } }
                    .onChange(of: audio.liveSegments.count) { _, _ in
                        if followsLive { proxy.scrollTo("liveEnd", anchor: .bottom) }
                    }
                    .onChange(of: audio.liveSegments.last?.text) { _, _ in
                        if followsLive { proxy.scrollTo("liveEnd", anchor: .bottom) }
                    }
                    if !followsLive {
                        Button(NNL("Jump to live"), systemImage: "arrow.down") {
                            followsLive = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("liveEnd", anchor: .bottom) }
                        }.buttonStyle(NeoControlStyle()).padding(.bottom, 12)
                    }
                }
            }
            if audio.liveIsProvisional {
                Text(NNL("Live captions may change.")).font(.caption2).foregroundStyle(.secondary).padding(.bottom, 8)
            }
        }
    }

    private var recordings: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if store.notebook == nil, let origin = audio.originNotebookID {
                    Button(NNL("Open original notebook"), systemImage: "book.closed") { store.open(origin) }
                        .buttonStyle(NeoControlStyle()).padding(.vertical, 24)
                } else if audio.clips.isEmpty {
                    Text(NNL("No recordings yet.")).foregroundStyle(.secondary).padding(.vertical, 30)
                }
                ForEach(Array(audio.clips.enumerated()), id: \.element.id) { index, clip in
                    recordingCard(clip, index: index)
                }
            }.padding(16)
        }
    }

    private func recordingCard(_ clip: NNAudioClip, index: Int) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    if audio.playingID == clip.id { audio.stopPlayback() } else { audio.play(clip) }
                } label: {
                    Image(systemName: audio.playingID == clip.id ? "stop.circle.fill" : "play.circle")
                        .font(.title2).frame(width: 40, height: 44)
                }.accessibilityLabel(NNL(audio.playingID == clip.id ? "Stop playback" : "Play recording"))
                    .disabled(audio.recordingID != nil)
                VStack(alignment: .leading, spacing: 3) {
                    Text(clip.displayName ?? (NNL("Recording") + " \(index + 1)"))
                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(NNTime.format(clip.duration) + " · " + clip.created.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(role: .destructive) {
                    if selectedClip == clip.id { selectedClip = nil }
                    audio.delete(clip)
                } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                    .accessibilityLabel(NNL("Delete recording")).disabled(store.preferences.readOnly)
            }
            if renamingClip == clip.id {
                HStack {
                    TextField(NNL("Recording name"), text: $nameDraft).textFieldStyle(NeoTextFieldStyle())
                        .onSubmit { audio.rename(clip, to: nameDraft); renamingClip = nil }
                    Button(NNL("Save")) { audio.rename(clip, to: nameDraft); renamingClip = nil }
                }
            }
            HStack {
                Button(NNL("Rename")) { renamingClip = clip.id; nameDraft = clip.displayName ?? "" }
                    .disabled(store.preferences.readOnly)
                Spacer(minLength: 4)
                NeoMenu {
                    Button(NNL("Transcribe with Whisper")) { audio.transcribe(clip) }
                        .disabled(audio.isWorking || audio.recordingID != nil || store.preferences.readOnly)
                    if let transcript = clip.transcript {
                        ShareLink(item: transcript.text) { Label(NNL("Share transcript"), systemImage: "square.and.arrow.up") }
                    }
                } label: { Label(NNL("More"), systemImage: "ellipsis") }
            }.font(.caption)
            if audio.playingID == clip.id {
                HStack {
                    Button { audio.seekPlayback(by: -10) } label: { Image(systemName: "gobackward.10").frame(width: 44, height: 44) }
                    Text(NNTime.format(audio.playbackTime)).font(.caption.monospacedDigit())
                    Button { audio.seekPlayback(by: 10) } label: { Image(systemName: "goforward.10").frame(width: 44, height: 44) }
                    Spacer(minLength: 0)
                    NeoMenu {
                        ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                            Button(String(format: "%g×", rate)) { audio.setPlaybackRate(rate) }
                        }
                    } label: { Text(String(format: "%g×", audio.playbackRate)).font(.caption.monospacedDigit()) }
                    .accessibilityLabel(NNL("Playback speed"))
                }
            }
            if let transcript = clip.transcript {
                Button {
                    selectedClip = selectedClip == clip.id ? nil : clip.id
                } label: {
                    HStack {
                        Label(NNL("Transcript"), systemImage: "text.bubble")
                        Spacer()
                        Image(systemName: selectedClip == clip.id ? "chevron.up" : "chevron.down")
                    }.font(.subheadline)
                }
                if selectedClip == clip.id {
                    ForEach(transcript.segments) { segment in
                        VStack(alignment: .leading, spacing: 4) {
                            Button(NNTime.format(segment.start)) { audio.play(clip, at: segment.start) }
                                .font(.caption.monospacedDigit()).disabled(audio.recordingID != nil)
                            Text(segment.text).font(.subheadline).textSelection(.enabled)
                        }.padding(.top, 8)
                    }
                    let cues = audio.cues(for: clip)
                    ForEach(Array(cues.prefix(100))) { cue in
                        Button {
                            audio.play(clip, at: cue.seconds); audio.selectSection(for: cue); jump(cue.viewport)
                        } label: {
                            Label(NNTime.format(cue.seconds), systemImage: "bookmark").font(.caption)
                        }.disabled(audio.recordingID != nil)
                    }
                }
            }
            if audio.transcribingClipID == clip.id {
                ProgressView(value: audio.transcriptionProgress)
                Button(NNL("Stop transcription")) { audio.cancelTranscription() }.font(.caption)
            }
        }.padding(12).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

@MainActor struct NNAudioWorkspaceSheet: View {
    @ObservedObject var store: NNStore
    @ObservedObject var audio: NNAudioController
    var jump: (NNViewport) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = true
    @State private var expandedClip: UUID?
    @State private var showOriginal = false

    private var controlsLocked: Bool {
        audio.recordingID != nil || audio.isWorking || audio.whisper.isBusy || audio.isInstallingAppleLanguage
    }
    var body: some View {
        NeoNavigationStack {
            NeoList {
                recordingControls
                if let notice = audio.transcriptionNotice {
                    Section { Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary) }
                }
                if (audio.recordingID != nil || audio.isFinalizing) && audio.settings.mode.hasLiveTranscript { liveTranscript }
                if let url = audio.pendingRecordingURL {
                    Section(NNL("Unsaved recording")) {
                        Text(NNL("Keep Neo Notes open until the recording is saved or exported.")).font(.footnote)
                        Button(NNL("Retry saving")) { audio.retrySavingRecording() }
                        ShareLink(item: url) { Label(NNL("Export recording"), systemImage: "square.and.arrow.up") }
                    }
                }
                if audio.hasPendingTranscript {
                    Section { Button(NNL("Retry saving")) { audio.retrySavingTranscript() } }
                }
                Section {
                    DisclosureGroup(NNL("Transcription settings"), isExpanded: $showSettings) { settingsControls }
                }
                if showSettings { modelDownloads }
                ForEach(audio.clips) { clip in clipSection(clip) }
            }
            .neoNavigationTitle(NNL("Audio and transcripts"))
            .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { dismiss() } } }
            .onChange(of: store.preferences.transcription) { _, _ in store.savePreferences() }
            .task(id: store.preferences.transcription.language) { await audio.refreshAvailability() }

        }
    }

    private var recordingControls: some View {
        Section {
            if audio.recordingID != nil {
                LabeledContent(NNL("Recording")) { Text(NNTime.format(audio.elapsed)).monospacedDigit().foregroundStyle(.red) }
                Button(NNL("Stop recording"), systemImage: "stop.circle.fill", role: .destructive) { audio.stopRecording() }
            } else if audio.isFinalizing {
                ProgressView(NNL("Finishing transcript…"))
                Button(NNL("Stop transcription")) { audio.cancelTranscription() }
            } else if audio.supported {
                Button(NNL("Start recording"), systemImage: "mic.circle.fill") {
                    showSettings = false; Task { await audio.start() }
                }.disabled(store.notebook == nil || store.preferences.readOnly || controlsLocked || audio.pendingRecordingURL != nil)
                Text(NNL(audio.settings.mode.titleKey)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(NNL("Recording is not available in this version of Neo. You can still play existing recordings.")).font(.footnote)
            }
            if let reason = audio.modeBlockReason(audio.settings.mode) { Text(NNL(reason)).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text(NNL("Audio")) } footer: {
            Text(NNL("Recording stops when this app closes or leaves the foreground. Ink positions are saved as audio bookmarks. Maximum recording length: two hours."))
        }
    }

    private var liveTranscript: some View {
        Section {
            if audio.liveSegments.isEmpty {
                Text(NNL("Listening… Captions will appear here when speech is recognized.")).foregroundStyle(.secondary)
            } else {
                Text(audio.liveSegments.suffix(10).map(\.text).joined(separator: " "))
                    .textSelection(.enabled).font(.body)
            }
            if audio.settings.mode != .recordOnly {
                Button(NNL("Stop transcription and keep recording")) { audio.cancelTranscription() }
            }
        } header: { Text(NNL(audio.liveIsProvisional ? "Live transcript · provisional" : "Live transcript")) }
        footer: { Text(NNL("Captions may change or contain mistakes. The original audio is always retained.")) }
    }

    @ViewBuilder private var settingsControls: some View {
        NeoPicker(NNL("Spoken language"), selection: $store.preferences.transcription.language) {
            Text(NNL("English")).tag("en-CA")
            Text(NNL("French")).tag("fr-CA")
        }.disabled(controlsLocked)
        ForEach(NNTranscriptionMode.allCases) { mode in
            let reason = audio.modeBlockReason(mode)
            Button {
                select(mode, acknowledged: mode.hasLiveTranscript)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: audio.settings.mode == mode ? "checkmark.circle.fill" : "circle")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(NNL(mode.titleKey))
                        if let reason { Text(NNL(reason)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 44)
            }.disabled(reason != nil || controlsLocked || store.preferences.readOnly)
        }
        Text(NNL("Live captions use more battery and may warm the device. System captions use less power than live Whisper. You can change this choice before the next recording."))
            .font(.footnote).foregroundStyle(.secondary)
        NeoPicker(NNL("Whisper model for live captions"), selection: $store.preferences.transcription.liveWhisperModel) {
            ForEach(NNWhisperModelID.allCases.filter(\.allowsLive)) { model in
                Text(NNL(model.titleKey)).tag(model.rawValue)
                    .disabled(audio.downloadBlockReason(model) != nil)
            }
        }.disabled(controlsLocked || store.preferences.readOnly)
        NeoPicker(NNL("Whisper model after recording"), selection: $store.preferences.transcription.finalWhisperModel) {
            ForEach(NNWhisperModelID.allCases) { model in
                Text(NNL(model.titleKey)).tag(model.rawValue)
                    .disabled(audio.downloadBlockReason(model) != nil)
            }
        }.disabled(controlsLocked || store.preferences.readOnly)
        Text(NNL("A larger model may improve recognition, but accuracy depends on the recording, language and speaker. Live captions use smaller models; the largest option is for a later pass."))
            .font(.footnote).foregroundStyle(.secondary)
        if audio.device.lowPowerMode {
            Label(NNL("Low Power Mode is on. Recording only or transcription afterward uses less power during the session."), systemImage: "battery.25").font(.footnote)
        }
        if audio.device.simulator {
            Text(NNL("Simulator memory does not represent an iPhone or iPad. Verify model performance on a physical device.")).font(.footnote).foregroundStyle(.secondary)
        }
        Text(NNL("Speech stays on this device. Neo Notes downloads models only when you choose Download. No cloud transcription or generative assistant is used."))
            .font(.footnote).foregroundStyle(.secondary)
    }

    private var modelDownloads: some View {
        Section {
            if let availability = audio.appleAvailability {
                VStack(alignment: .leading, spacing: 6) {
                    Text(NNL("System speech"))
                    Text(NNL(availability.supported && availability.installed ? "Available on this device" : availability.reasonKey ?? "On-device speech is unavailable."))
                        .font(.caption).foregroundStyle(.secondary)
                    if availability.supported && !availability.installed {
                        Button(NNL("Download language")) { audio.installAppleLanguage() }
                            .disabled(controlsLocked || !audio.downloadSupported || store.preferences.readOnly)
                    }
                }
            } else { ProgressView(NNL("Checking on-device speech support…")) }
            if audio.isInstallingAppleLanguage {
                ProgressView(NNL("Installing system speech language…"))
                Button(NNL("Stop waiting for language download")) { audio.cancelDownloads() }
            }
            ForEach(NNWhisperModelID.allCases) { model in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(NNL(model.titleKey)).font(.body.weight(.medium))
                        Spacer()
                        Text(Self.bytes(model.downloadBytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if audio.whisper.downloading == model {
                        if let progress = audio.whisper.downloadProgress { ProgressView(value: progress) }
                        else { ProgressView() }
                        Button(NNL("Cancel download")) { audio.cancelDownloads() }
                    } else if audio.whisper.isInstalled(model) {
                        HStack {
                            Label(NNL("Downloaded"), systemImage: "checkmark.circle").font(.caption)
                            Spacer()
                            Button(NNL("Remove model"), role: .destructive) { audio.remove(model) }
                                .disabled(controlsLocked || store.preferences.readOnly)
                        }
                    } else {
                        Button { audio.download(model) } label: {
                            Label(NNL("Download") + " · " + Self.bytes(model.downloadBytes), systemImage: "arrow.down.circle")
                        }.disabled(audio.downloadBlockReason(model) != nil || controlsLocked || store.preferences.readOnly)
                    }
                    if let reason = audio.downloadBlockReason(model) {
                        Text(NNL(reason)).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
            }
            Button(NNL("Refresh device availability")) { Task { await audio.refreshAvailability() } }
                .disabled(controlsLocked)
            if let issue = audio.speechStorageIssue {
                Text(NNL("Speech model storage could not be opened. Tap Refresh to try again.") + " " + issue)
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text(NNL("On-device speech models")) } footer: {
            Text(NNL("Downloads use internet data and additional storage. Speech recognition runs on this device. Apple manages shared system language downloads."))
            Text(NNL("The 8 GB memory class is a minimum app policy, not a speed guarantee. Available app memory, temperature and model size are checked separately. Model files are not included in notebook backups."))
        }
    }

    private func clipSection(_ clip: NNAudioClip) -> some View {
        Section {
            HStack {
                VStack(alignment: .leading) {
                    Text(clip.displayName ?? NNL("Recording"))
                    Text(clip.created, style: .date).font(.caption).foregroundStyle(.secondary)
                    Text(NNTime.format(clip.duration)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if audio.playingID == clip.id {
                    Text(NNTime.format(audio.playbackTime)).font(.caption.monospacedDigit())
                    Button { audio.stopPlayback() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel(NNL("Stop playback"))
                } else {
                    Button { audio.play(clip) } label: { Image(systemName: "play.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel(NNL("Play recording")).disabled(audio.recordingID != nil)
                }
            }
            if audio.transcribingClipID == clip.id {
                ProgressView(NNL("Transcribing on this device…"), value: audio.transcriptionProgress)
                Button(NNL("Stop transcription")) { audio.cancelTranscription() }
            } else {
                Button(NNL(clip.transcript == nil ? "Transcribe with Whisper" : "Run a new Whisper pass"), systemImage: "waveform.badge.magnifyingglass") {
                    audio.transcribe(clip)
                }.disabled(controlsLocked || store.preferences.readOnly || !audio.transcriptionSupported || audio.whisperBlockReason(audio.finalModel, live: false) != nil)
            }
            if let transcript = clip.transcript {
                DisclosureGroup(isExpanded: Binding(get: { expandedClip == clip.id }, set: { expandedClip = $0 ? clip.id : nil; showOriginal = false })) {
                    if transcript.originalSegments != nil {
                        NeoToggle(NNL("Show original first pass"), isOn: $showOriginal)
                    }
                    let segments = showOriginal ? (transcript.originalSegments ?? transcript.segments) : transcript.segments
                    if segments.isEmpty { Text(NNL("No speech was recognized.")).foregroundStyle(.secondary) }
                    ForEach(segments) { segment in
                        HStack(alignment: .top, spacing: 10) {
                            Button { audio.play(clip, at: segment.start) } label: {
                                Text(NNTime.format(segment.start)).font(.caption.monospacedDigit()).frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel(NNL("Play this passage") + " " + NNTime.format(segment.start))
                                .disabled(audio.recordingID != nil)
                            Text(segment.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    ShareLink(item: segments.map(\.text).joined(separator: " ")) { Label(NNL("Share transcript"), systemImage: "square.and.arrow.up") }
                } label: {
                    Label(NNL(transcript.status == .complete ? "Transcript" : "Transcript · first pass"), systemImage: "text.bubble")
                }
            }
            Button(NNL("Delete recording"), systemImage: "trash", role: .destructive) { audio.delete(clip) }
                .disabled(store.preferences.readOnly)
            let cues = audio.cues(for: clip)
            ForEach(Array(cues.suffix(100))) { cue in
                Button { audio.play(clip, at: cue.seconds); audio.selectSection(for: cue); jump(cue.viewport); dismiss() } label: {
                    Label(NNTime.format(cue.seconds), systemImage: "bookmark").font(.subheadline.monospacedDigit())
                }.disabled(audio.recordingID != nil)
            }
        }
    }

    private func select(_ mode: NNTranscriptionMode, acknowledged: Bool) {
        store.preferences.transcription.mode = mode
        if acknowledged {
            store.preferences.transcription.acknowledgedLiveBatteryCost = true
            if mode.usesWhisperLive { store.preferences.transcription.acknowledgedWhisperLiveBatteryCost = true }
        }
        store.savePreferences()
    }
    private static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .decimal) }
}


// MARK: - SOURCE: NNLibraryUI.swift

import SwiftUI
import UIKit
import PencilKit
import PDFKit
import UniformTypeIdentifiers
import Combine

/// Shared, restrained interface palette. Paper colour remains a notebook setting.
@MainActor enum NNTheme {
    static let accent = Color(uiColor: UIColor(nnHex: "527B2B"))
    static var background: Color { Neo.canvas }
    static var rail: Color { Neo.inset }
    static var surface: Color { Neo.surface }
    static var separator: Color { Neo.separator }
    static let selected = adaptive("E1E9D7", "35462D")
    private static func adaptive(_ light: String, _ dark: String) -> Color {
        Color(uiColor: UIColor { traits in UIColor(nnHex: traits.userInterfaceStyle == .dark ? dark : light) })
    }
}

private enum NNLibraryRoute: Hashable {
    case home, notes, templates, trash, folder(UUID)
}
private enum NNLibraryFilter: String, CaseIterable, Identifiable {
    case all = "All Notes", recent = "Recents", favorites = "Favorites", unfiled = "Unfiled"
    var id: Self { self }
}
private enum NNLibrarySort: String, CaseIterable, Identifiable {
    case modified = "Modified date", title = "Title"
    var id: Self { self }
}
private struct NNLibraryFolderRow: Identifiable {
    var folder: NNFolder
    var depth: Int
    var hasChildren: Bool
    var id: UUID { folder.id }
}
private struct NNLibraryNameDraft: Identifiable {
    enum Kind { case newFolder(UUID?), renameFolder(UUID), renameNote(UUID) }
    var id = UUID()
    var title: String
    var initial: String
    var kind: Kind
}

/// The library follows the same spatial model as the notebook editor:
/// navigation stays on the left, previews occupy the rest of the window.
@MainActor struct NNLibraryView: View {
    @ObservedObject var store: NNStore
    var protectedNotebookID: UUID? = nil
    @State private var route: NNLibraryRoute = .notes
    @State private var filter: NNLibraryFilter = .all
    @State private var sort: NNLibrarySort = .modified
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var listView = false
    @State private var showSidebar = false
    @State private var showImporter = false
    @State private var showPreferences = false
    @State private var nameDraft: NNLibraryNameDraft?
    @State private var collapsedFolders: Set<UUID> = []
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var selectionAnchor: UUID?

    private var activeNotes: [NNNotebookInfo] { store.library.notebooks.filter { !$0.isTrashed } }
    private var folderID: UUID? {
        if case .folder(let id) = route { return id }
        return nil
    }
    private var title: String {
        switch route {
        case .home: return NNL("Home")
        case .notes: return NNL("All Notes")
        case .templates: return NNL("Paper templates")
        case .trash: return NNL("Recently Deleted")
        case .folder(let id): return store.library.folders.first(where: { $0.id == id })?.name ?? NNL("Notes")
        }
    }
    private var notes: [NNNotebookInfo] {
        let scope = folderID.map { descendants(of: $0) }
        let filtered = store.library.notebooks.filter { item in
            guard item.isTrashed == (route == .trash) else { return false }
            if let scope, let id = item.folderID {
                if !scope.contains(id) { return false }
            } else if scope != nil { return false }
            if !query.isEmpty && !item.title.localizedCaseInsensitiveContains(query) { return false }
            if route == .notes || folderID != nil {
                if filter == .favorites && !item.favorite { return false }
                if filter == .unfiled && item.folderID != nil { return false }
            }
            return true
        }
        if sort == .title && filter != .recent {
            return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return filtered.sorted { $0.modified > $1.modified }
    }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 840
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if wide {
                        sidebar
                            .frame(width: min(310, max(250, geometry.size.width * 0.30)))
                        Rectangle().fill(NNTheme.separator).frame(width: 1)
                    }
                    mainContent(showMenu: !wide)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityHidden(!wide && showSidebar)
                }
                if !wide && showSidebar {
                    Color.black.opacity(0.2).onTapGesture { showSidebar = false }
                        .accessibilityLabel(NNL("Close folders"))
                        .accessibilityAddTraits(.isButton)
                    sidebar.frame(width: min(320, max(220, geometry.size.width - 48)))
                        .shadow(color: .black.opacity(0.15), radius: 18, x: 8)
                        .transition(.move(edge: .leading))
                }
            }
            .background(NNTheme.background)
            .animation(.easeInOut(duration: 0.18), value: showSidebar)
        }
        .tint(NNTheme.accent)
        // Neo's own navigation remains reachable when the notebook is closed.
        
        .neoSheet(item: $nameDraft) { draft in
            NNLibraryNameSheet(title: draft.title, initial: draft.initial) { name in
                switch draft.kind {
                case .newFolder(let parent): store.addFolder(name, parentID: parent)
                case .renameFolder(let id): store.renameFolder(id, to: name)
                case .renameNote(let id): _ = store.updateLibraryNotebook(id) { $0.title = name }
                }
            }
        }
        .neoSheet(isPresented: $showPreferences) {
            NeoNavigationStack {
                NeoForm {
                    Section(NNL("Writing")) {
                        NeoToggle(NNL("Draw with a finger"), isOn: $store.preferences.fingerDrawing)
                        NeoPicker(NNL("Toolbar position"), selection: $store.preferences.dock) {
                            ForEach(NNDock.allCases, id: \.self) { Text(NNL($0.label)).tag($0) }
                        }
                    }
                    Section {
                        Button(NNL("Recently Deleted"), systemImage: "trash") {
                            showPreferences = false; navigate(.trash)
                        }
                    } footer: {
                        Text(NNL("Deleted notebooks remain available here until you restore them."))
                    }
                }
                .neoNavigationTitle(NNL("Settings"))
                .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Done")) { showPreferences = false } } }
                .onDisappear { store.savePreferences() }
            }.presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: NNImportTypes.documents, allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let destinationFolder = folderID
                Task {
                    await store.importFile(url, intoCurrentSection: false)
                    if let destinationFolder, store.notebook != nil {
                        store.edit(recordUndo: false) { $0.folderID = destinationFolder }
                        _ = store.flush()
                    }
                }
            case .failure(let error): store.fail(error)
            }
        }
        .neoFileDrop(isEnabled: store.storageAvailable && !store.busy && nameDraft == nil && !showPreferences,
                     allowedContentTypes: NNImportTypes.documents) { urls in
            let destination = folderID
            for url in urls {
                await store.importFile(url, intoCurrentSection: false)
                if let destination, store.notebook != nil {
                    store.edit(recordUndo: false) { $0.folderID = destination }; _ = store.flush()
                }
            }
        }
        .onChange(of: store.library.notebooks.map(\.id)) { _, ids in selection.formIntersection(ids) }
        .neoCommands([
            NeoCommand(id: "notes.library.new", title: NNL("New note"), key: "n", modifiers: .command,
                       isEnabled: store.storageAvailable && nameDraft == nil && !showPreferences && !showImporter,
                       action: { createNote() }),
            NeoCommand(id: "notes.library.search", title: NNL("Search"), key: "f", modifiers: .command,
                       isEnabled: nameDraft == nil && !showPreferences && !showImporter,
                       action: { navigate(.notes); showSidebar = true; searchFocused = true }),
            NeoCommand(id: "notes.library.import", title: NNL("Import a file"), key: "o", modifiers: .command,
                       isEnabled: store.storageAvailable && nameDraft == nil && !showPreferences && !showImporter,
                       action: { showImporter = true })
        ])
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { showPreferences = true } label: {
                    Image(systemName: "gearshape").font(.system(size: 24, weight: .regular)).frame(width: 44, height: 44)
                }.accessibilityLabel(NNL("Settings"))
                Spacer()
                Text(NNL("Neo Notes")).font(.headline).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.top, 12)
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(NNL("Search"), text: $query)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { if route == .templates || route == .home { navigate(.notes) } }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel(NNL("Clear search"))
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(NNTheme.separator, lineWidth: 1))
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 24)

            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    navigationRow("Home", symbol: "house", destination: .home)
                    navigationRow("Notes", symbol: "square.and.pencil", destination: .notes, count: activeNotes.count)
                    navigationRow("Templates", symbol: "rectangle.3.group", destination: .templates)
                    HStack {
                        Text(NNL("Folders")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button { presentNewFolder(parent: nil) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                            .accessibilityLabel(NNL("New folder"))
                            .disabled(!store.storageAvailable)
                    }.padding(.leading, 12).padding(.top, 20)
                    if store.library.folders.isEmpty {
                        Button(NNL("Create a folder")) { presentNewFolder(parent: nil) }
                            .font(.subheadline).padding(.horizontal, 12).padding(.vertical, 10)
                            .disabled(!store.storageAvailable)
                    }
                    ForEach(folderRows) { row in folderRow(row) }
                    navigationRow("Recently Deleted", symbol: "trash", destination: .trash)
                        .padding(.top, 20)
                }.padding(.horizontal, 12).padding(.bottom, 24)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(NNTheme.rail)
    }

    private func navigationRow(_ label: String, symbol: String, destination: NNLibraryRoute, count: Int? = nil) -> some View {
        Button { navigate(destination) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 21, weight: .regular)).frame(width: 28)
                Text(NNL(label)).font(.body.weight(route == destination ? .semibold : .regular))
                Spacer(minLength: 0)
                if let count { Text(count, format: .number).font(.subheadline.weight(.semibold)).monospacedDigit() }
            }.padding(.horizontal, 12).frame(minHeight: 48)
                .background(route == destination ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
            .accessibilityAddTraits(route == destination ? .isSelected : [])
    }

    private func mainContent(showMenu: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if showMenu {
                    Button { showSidebar = true } label: { Image(systemName: "sidebar.left").font(.title3).frame(width: 44, height: 44) }
                        .accessibilityLabel(NNL("Show folders"))
                }
                if selecting {
                    Text(String(format: NNL("Selected: %d"), selection.count)).font(.headline)
                    Button(NNL("Done")) { selecting = false; selection.removeAll() }
                }
                Spacer(minLength: 0)
                if route != .templates { libraryMenu }
                newNoteMenu
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)

            if selecting { selectionBar.padding(.horizontal, 24).padding(.bottom, 10) }

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if route == .home && query.isEmpty { homeContent }
                    else if route == .templates && query.isEmpty { templatesContent }
                    else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(query.isEmpty ? title : NNL("Search results"))
                                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                                .lineLimit(2).minimumScaleFactor(0.8)
                            if route == .notes || folderID != nil { filterTabs }
                            if route == .trash {
                                Text(NNL("Restore a notebook to put it back where it belongs."))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        if notes.isEmpty { emptyState }
                        else { noteCollection(notes) }
                    }
                }.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 32)
            }
        }
    }

    private var filterTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(NNLibraryFilter.allCases.filter { folderID == nil || $0 != .unfiled }) { option in
                    Button { filter = option; selection.removeAll() } label: {
                        VStack(spacing: 8) {
                            Text(NNL(option.rawValue)).font(.subheadline.weight(.semibold))
                                .foregroundStyle(filter == option ? Color.primary : Color.secondary)
                            Capsule().fill(filter == option ? NNTheme.accent : .clear).frame(height: 3)
                        }.fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
                    }.accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
        }
    }

    private var libraryMenu: some View {
        NeoMenu {
            NeoPicker(NNL("View"), selection: $listView) {
                Label(NNL("Grid"), systemImage: "square.grid.2x2").tag(false)
                Label(NNL("List"), systemImage: "list.bullet").tag(true)
            }
            Button(NNL(selecting ? "Done selecting" : "Select notes"), systemImage: "checkmark.circle") {
                selecting.toggle(); selection.removeAll()
            }
            NeoPicker(NNL("Sort by"), selection: $sort) {
                ForEach(NNLibrarySort.allCases) { Text(NNL($0.rawValue)).tag($0) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 23)).frame(width: 44, height: 44)
        }.accessibilityLabel(NNL("Library options"))
    }

    private var newNoteMenu: some View {
        NeoMenu {
            Button(NNL("New note"), systemImage: "doc") { createNote() }
            Button(NNL("Borderless notebook"), systemImage: "infinity") { createNote(layout: .canvas) }
            Button(NNL("Import a file"), systemImage: "square.and.arrow.down") { showImporter = true }
            Button(NNL("Choose paper"), systemImage: "doc.text.image") { navigate(.templates) }
            Divider()
            Button(NNL("New folder"), systemImage: "folder.badge.plus") { presentNewFolder(parent: folderID) }
        } label: {
            Label(NNL("New"), systemImage: "plus").font(.headline)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .foregroundStyle(.white).background(NNTheme.accent, in: RoundedRectangle(cornerRadius: 12))
        }.disabled(!store.storageAvailable)
    }

    @ViewBuilder private func noteCollection(_ values: [NNNotebookInfo]) -> some View {
        if listView {
            LazyVStack(spacing: 12) {
                ForEach(values) { info in noteRow(info) }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 380), spacing: 18)], alignment: .leading, spacing: 22) {
                ForEach(values) { info in noteCard(info) }
            }
        }
    }

    private func noteCard(_ info: NNNotebookInfo) -> some View {
        Button { activate(info) } label: {
            VStack(alignment: .leading, spacing: 0) {
                NNLibraryThumbnail(info: info, store: store)
                    .aspectRatio(0.77, contentMode: .fit)
                    .overlay(alignment: .topLeading) { selectionBadge(info).padding(10) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(info.title).font(.headline).lineLimit(1).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text(info.modified, format: .dateTime.month(.abbreviated).day().year())
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if info.favorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(NNTheme.accent) }
                    }
                    if let folder = folder(for: info) {
                        Text(folder.name).font(.caption2.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .foregroundStyle(folderColor(folder))
                            .background(folderColor(folder).opacity(0.12), in: Capsule())
                    }
                }.padding(12).frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            }
            .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(selection.contains(info.id) ? NNTheme.accent : NNTheme.separator.opacity(0.55), lineWidth: selection.contains(info.id) ? 2 : 0.5))
            .shadow(color: .black.opacity(0.055), radius: 10, x: 0, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
            .neoPointerActivation { modifiers in activate(info, modifiers: modifiers) }
            .overlay(alignment: .topTrailing) { if !selecting { noteMenu(info).padding(7) } }
            .neoContextMenu { noteActions(info) }
            .accessibilityLabel(info.title)
            .accessibilityHint(NNL(info.isTrashed ? "Restore this notebook from its menu." : "Open notebook"))
    }

    private func noteRow(_ info: NNNotebookInfo) -> some View {
        HStack(spacing: 14) {
            Button { activate(info) } label: {
                HStack(spacing: 14) {
                    if selecting { selectionBadge(info) }
                    NNLibraryThumbnail(info: info, store: store).frame(width: 65, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(NNTheme.separator, lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 7) {
                        Text(info.title).font(.headline).lineLimit(2).foregroundStyle(.primary)
                        HStack(spacing: 8) {
                            Text(info.modified, format: .dateTime.month(.abbreviated).day().year())
                            if let f = folder(for: info) { Text(f.name).foregroundStyle(folderColor(f)) }
                        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if info.favorite { Image(systemName: "star.fill").foregroundStyle(NNTheme.accent).font(.caption) }
                }.contentShape(Rectangle())
            }
            .neoPointerActivation { modifiers in activate(info, modifiers: modifiers) }
            if !selecting { noteMenu(info) }
        }.padding(12).background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            .neoContextMenu { noteActions(info) }
    }

    private func noteMenu(_ info: NNNotebookInfo) -> some View {
        NeoMenu { noteActions(info) } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(NNTheme.surface, in: Circle())
        }.accessibilityLabel(NNL("Note actions") + ": " + info.title)
    }

    @ViewBuilder private func noteActions(_ info: NNNotebookInfo) -> some View {
        if info.isTrashed {
            Button(NNL("Restore"), systemImage: "arrow.uturn.backward") {
                _ = store.updateLibraryNotebook(info.id) { $0.isTrashed = false }
            }
        } else {
            Button(NNL("Open"), systemImage: "doc") { store.open(info.id) }
            Button(NNL("Rename"), systemImage: "pencil") {
                nameDraft = NNLibraryNameDraft(title: NNL("Rename notebook"), initial: info.title, kind: .renameNote(info.id))
            }
            Button(NNL(info.favorite ? "Remove favorite" : "Favorite"), systemImage: info.favorite ? "star.slash" : "star") {
                _ = store.updateLibraryNotebook(info.id) { $0.favorite.toggle() }
            }
            NeoMenu(NNL("Move to folder")) {
                Button(NNL("Unfiled")) { _ = store.updateLibraryNotebook(info.id) { $0.folderID = nil } }
                ForEach(store.library.folders) { destination in
                    Button(folderPath(destination)) { _ = store.updateLibraryNotebook(info.id) { $0.folderID = destination.id } }
                }
            }
            Button(NNL("Move to Trash"), systemImage: "trash", role: .destructive) {
                _ = store.updateLibraryNotebook(info.id) { $0.isTrashed = true }
            }.disabled(info.id == protectedNotebookID)
        }
    }

    @ViewBuilder private func selectionBadge(_ info: NNNotebookInfo) -> some View {
        if selecting {
            Image(systemName: selection.contains(info.id) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(selection.contains(info.id) ? NNTheme.accent : Color.secondary)
                .padding(3).background(NNTheme.surface, in: Circle())
        }
    }

    private var selectionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                Button(NNL("Select all")) { selection = Set(notes.map(\.id)) }
                if route == .trash {
                    Button(NNL("Restore"), systemImage: "arrow.uturn.backward") {
                        changeSelected { $0.isTrashed = false }
                    }.disabled(selection.isEmpty)
                } else {
                    NeoMenu(NNL("Move to folder"), systemImage: "folder") {
                        Button(NNL("Unfiled")) { changeSelected { $0.folderID = nil } }
                        ForEach(store.library.folders) { folder in
                            Button(folderPath(folder)) { changeSelected { $0.folderID = folder.id } }
                        }
                    }.disabled(selection.isEmpty)
                    Button(NNL("Move to Trash"), systemImage: "trash", role: .destructive) {
                        changeSelected { $0.isTrashed = true }
                    }.disabled(selection.isEmpty || (protectedNotebookID.map { selection.contains($0) } ?? false))
                }
            }.font(.subheadline.weight(.semibold)).padding(.vertical, 9)
        }
    }

    private var homeContent: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                Text(NNL("Pick up where you left off.")).font(.subheadline).foregroundStyle(.secondary)
            }.padding(.top, 14)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                homeAction("New note", symbol: "square.and.pencil") { createNote() }
                homeAction("Import a file", symbol: "square.and.arrow.down") { showImporter = true }
                homeAction("Choose paper", symbol: "doc.text.image") { navigate(.templates) }
                homeAction("Borderless canvas", symbol: "infinity") { createNote(layout: .canvas) }
            }
            if !activeNotes.isEmpty {
                Text(NNL("Recent notes")).font(.title2.bold())
                noteCollection(Array(activeNotes.sorted { $0.modified > $1.modified }.prefix(9)))
                let favorites = activeNotes.filter(\.favorite).sorted { $0.modified > $1.modified }
                if !favorites.isEmpty {
                    Text(NNL("Favorite notes")).font(.title2.bold())
                    noteCollection(Array(favorites.prefix(6)))
                }
            } else { emptyState }
        }
    }

    private func homeAction(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 25, weight: .regular))
                Text(NNL(label)).font(.headline).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, minHeight: 108)
                .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(NNTheme.separator, lineWidth: 1))
        }.disabled(!store.storageAvailable)
    }

    private var templatesContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(NNL("Paper templates")).font(.system(.largeTitle, design: .rounded, weight: .heavy))
            Text(NNL("Start with your paper. Change its colour, spacing and size inside the note."))
                .font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 340), spacing: 18)], spacing: 22) {
                ForEach(NNPaper.allCases, id: \.self) { paper in
                    Button { createNote(paper: paper) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            NNLibraryPaperSample(paper: paper).aspectRatio(0.77, contentMode: .fit)
                            Text(NNL(paper.label)).font(.headline).padding(14)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(NNTheme.separator, lineWidth: 1))
                    }.disabled(!store.storageAvailable)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: query.isEmpty ? (route == .trash ? "trash" : "doc") : "magnifyingglass")
                .font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(NNL(!query.isEmpty ? "No matching notes" : route == .trash ? "No notebooks in Trash" : "A fresh page awaits"))
                .font(.title3.weight(.semibold))
            Text(NNL(!query.isEmpty ? "Try a different title or search term." : route == .trash ? "Deleted notebooks stay here so you can restore them." : "Create a notebook or import a document to begin."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if query.isEmpty && route != .trash {
                Button(NNL("Create notebook")) { createNote() }.buttonStyle(NeoControlStyle(emphasis: .primary)).disabled(!store.storageAvailable)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 64).padding(.horizontal, 24)
    }

    private func folderRow(_ row: NNLibraryFolderRow) -> some View {
        HStack(spacing: 0) {
            Button { navigate(.folder(row.id)) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").font(.system(size: 17)).foregroundStyle(folderColor(row.folder))
                    Text(row.folder.name).lineLimit(1).font(.body.weight(folderID == row.id ? .semibold : .regular))
                    Spacer(minLength: 0)
                }.padding(.leading, 12 + CGFloat(min(row.depth, 5)) * 15).frame(minHeight: 46).contentShape(Rectangle())
            }
            if row.hasChildren {
                Button {
                    if collapsedFolders.contains(row.id) { collapsedFolders.remove(row.id) }
                    else { collapsedFolders.insert(row.id) }
                } label: {
                    Image(systemName: collapsedFolders.contains(row.id) ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold)).frame(width: 44, height: 44)
                }.accessibilityLabel(NNL(collapsedFolders.contains(row.id) ? "Expand folder" : "Collapse folder"))
            } else { Spacer().frame(width: 12) }
        }.background(folderID == row.id ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
            .neoContextMenu {
                Button(NNL("New subfolder"), systemImage: "folder.badge.plus") { presentNewFolder(parent: row.id) }
                Button(NNL("Rename"), systemImage: "pencil") {
                    nameDraft = NNLibraryNameDraft(title: NNL("Rename folder"), initial: row.folder.name, kind: .renameFolder(row.id))
                }
                Button(NNL("Remove folder"), systemImage: "folder.badge.minus", role: .destructive) {
                    store.removeFolder(row.id)
                    if folderID == row.id { navigate(.notes) }
                }
            }
    }

    private var folderRows: [NNLibraryFolderRow] {
        let folders = store.library.folders
        let ids = Set(folders.map(\.id))
        let hidden = collapsedFolders.reduce(into: Set<UUID>()) { result, id in
            result.formUnion(descendants(of: id).subtracting([id]))
        }
        var result: [NNLibraryFolderRow] = []
        var visited: Set<UUID> = []
        func visit(_ folder: NNFolder, depth: Int) {
            guard depth < 16, visited.insert(folder.id).inserted else { return }
            let children = folders.filter { $0.parentID == folder.id }
            result.append(NNLibraryFolderRow(folder: folder, depth: depth, hasChildren: !children.isEmpty))
            if !collapsedFolders.contains(folder.id) {
                for child in children { visit(child, depth: depth + 1) }
            }
        }
        for folder in folders where folder.parentID == nil || !ids.contains(folder.parentID!) { visit(folder, depth: 0) }
        // Invalid imported hierarchies never make a folder unreachable.
        for folder in folders where !visited.contains(folder.id) && !hidden.contains(folder.id) { visit(folder, depth: 0) }
        return result
    }
    private func descendants(of id: UUID) -> Set<UUID> {
        var found: Set<UUID> = [id], pending = [id]
        while let parent = pending.popLast() {
            for child in store.library.folders where child.parentID == parent {
                if found.insert(child.id).inserted { pending.append(child.id) }
            }
        }
        return found
    }
    private func folderPath(_ folder: NNFolder) -> String {
        var components = [folder.name], parent = folder.parentID, seen: Set<UUID> = [folder.id]
        while let id = parent, seen.insert(id).inserted,
              let found = store.library.folders.first(where: { $0.id == id }) {
            components.insert(found.name, at: 0); parent = found.parentID
        }
        return components.joined(separator: " / ")
    }
    private func folder(for info: NNNotebookInfo) -> NNFolder? { store.library.folders.first { $0.id == info.folderID } }
    private func folderColor(_ folder: NNFolder) -> Color {
        let colors = ["527B2B", "247D99", "7562AD", "BE6C32", "A05070", "338D78"]
        let index = folder.id.uuidString.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % colors.count }
        return Color(uiColor: UIColor(nnHex: folder.tint ?? colors[index]))
    }
    private func navigate(_ destination: NNLibraryRoute) {
        route = destination; filter = .all; selection.removeAll(); selecting = false; showSidebar = false
    }
    private func presentNewFolder(parent: UUID?) {
        nameDraft = NNLibraryNameDraft(title: NNL(parent == nil ? "New folder" : "New subfolder"), initial: "", kind: .newFolder(parent))
    }
    private func createNote(layout: NNLayout = .pages, paper: NNPaper = .blank) {
        let destination = folderID
        let date = Date.now.formatted(date: .abbreviated, time: .omitted)
        store.create(title: NNL("Note") + " " + date, layout: layout)
        guard store.notebook != nil else { return }
        store.edit(recordUndo: false) { note in
            note.folderID = destination
            if !note.sections.isEmpty { note.sections[0].paper = paper; note.sections[0].paperHex = "FFFFFF" }
        }
        _ = store.flush()
    }
    private func activate(_ info: NNNotebookInfo, modifiers: EventModifiers = []) {
        var pointerSelection = NeoSelectionState(ids: selection, anchor: selectionAnchor)
        if pointerSelection.activate(info.id, orderedIDs: notes.map(\.id), modifiers: modifiers) {
            selecting = true; selection = pointerSelection.ids; selectionAnchor = pointerSelection.anchor
        } else if selecting {
            if selection.contains(info.id) { selection.remove(info.id) } else { selection.insert(info.id) }
        } else if info.isTrashed {
            selecting = true; selection = [info.id]
        } else { store.open(info.id) }
    }
    private func changeSelected(_ action: (inout NNNotebook) -> Void) {
        for id in selection { _ = store.updateLibraryNotebook(id, action: action) }
        selection.removeAll(); selecting = false
    }
}

@MainActor private struct NNLibraryNameSheet: View {
    var title: String
    @State private var value: String
    var onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    init(title: String, initial: String, onSave: @escaping (String) -> Void) {
        self.title = title; _value = State(initialValue: initial); self.onSave = onSave
    }
    var body: some View {
        NeoNavigationStack {
            NeoForm {
                TextField(NNL("Name"), text: $value).focused($focused).submitLabel(.done).onSubmit(save)
            }.neoNavigationTitle(title).neoNavigationBarTitleDisplayMode(.inline)
                .neoToolbar {
                    NeoToolbarItem(placement: .cancellationAction) { Button(NNL("Cancel")) { dismiss() } }
                    NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Save"), action: save).disabled(!valid) }
                }
                .onAppear { focused = true }
        }.presentationDetents([.height(220)]).tint(NNTheme.accent)
    }
    private var valid: Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 100 }
    private func save() {
        guard valid else { return }
        onSave(value.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss()
    }
}

/// A thumbnail task keeps only its resulting raster. No full notebook or
/// projected PencilKit drawing survives in a card's view state.
@MainActor private struct NNLibraryThumbnail: View {
    var info: NNNotebookInfo
    var store: NNStore
    @State private var image: UIImage?
    @State private var loaded = false
    private var key: String { NNLibraryPreviewCache.key(info) }
    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else if !loaded { ProgressView().controlSize(.small).tint(.gray) }
            else { Text(NNL("Preview unavailable")).font(.caption).foregroundStyle(.gray) }
        }.clipped().accessibilityHidden(true)
            .task(id: key) {
                loaded = false; image = nil
                let result = await store.libraryPreviews.image(for: info, store: store)
                guard !Task.isCancelled else { return }
                image = result; loaded = true
            }
            .onDisappear { image = nil; loaded = false }
    }
}

/// Per-store, memory-bounded cover cache. Main-actor rendering naturally
/// serializes requests, and yielding before work drops cancelled offscreen jobs.
@MainActor final class NNLibraryPreviewCache {
    private let images = NSCache<NSString, UIImage>()
    private var failureKeys: Set<String> = []
    private var memoryObserver: AnyCancellable?
    init() {
        images.countLimit = 48
        images.totalCostLimit = 24 * 1024 * 1024
        memoryObserver = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.clear() } }
    }
    static func key(_ info: NNNotebookInfo) -> String { info.id.uuidString + ":" + String(info.modified.timeIntervalSince1970) }
    func clear() { images.removeAllObjects(); failureKeys.removeAll() }
    func image(for info: NNNotebookInfo, store: NNStore) async -> UIImage? {
        let name = Self.key(info)
        if let image = images.object(forKey: name as NSString) { return image }
        guard !failureKeys.contains(name) else { return nil }
        await Task.yield()
        guard !Task.isCancelled else { return nil }
        // A preceding queued request may have produced this cover while we yielded.
        if let image = images.object(forKey: name as NSString) { return image }
        let rendered: UIImage? = autoreleasepool {
            guard let note = try? store.libraryNotebook(info.id), let section = note.sections.first else { return nil }
            let size = CGSize(width: 360, height: 468)
            let bounds: CGRect
            if section.layout == .pages { bounds = NNPageRenderer.pageRect(0, section: section) }
            else if let firstPage = section.cards.first(where: { $0.kind == .pdf }) { bounds = firstPage.rect.cgRect }
            else { bounds = NNPageRenderer.bounds(of: section).insetBy(dx: -24, dy: -24) }
            guard !bounds.isNull, !bounds.isInfinite, bounds.width > 0, bounds.height > 0,
                  bounds.width.isFinite, bounds.height.isFinite else { return nil }
            let scale = min(size.width / bounds.width, size.height / bounds.height)
            guard scale.isFinite, scale > 0 else { return nil }
            let camera = NNViewport(x: bounds.midX, y: bounds.midY, scale: scale)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            let assets = NNAssetCache(store: store)
            defer { assets.clear() }
            let math = NNMathPresentation(section: section)
            return UIGraphicsImageRenderer(size: size, format: format).image { output in
                NNPageRenderer.draw(section: section, cache: assets, math: math, locale: .current,
                                    context: output.cgContext, viewport: camera, size: size, exporting: true)
                NNInkRenderer.render(state: section.ink, in: output.cgContext, viewport: camera, size: size, rasterScale: 1, paperBounds: section.canvasPaperBounds)
                NNPageRenderer.drawForeground(section: section, context: output.cgContext, viewport: camera, size: size, exporting: true)
            }
        }
        if let rendered {
            let cost = rendered.cgImage.map { $0.bytesPerRow * $0.height } ?? (360 * 468 * 4)
            images.setObject(rendered, forKey: name as NSString, cost: cost)
        } else {
            if failureKeys.count >= 64 { failureKeys.removeAll() }
            failureKeys.insert(name)
        }
        return rendered
    }
}

@MainActor private struct NNLibraryPaperSample: View {
    var paper: NNPaper
    var body: some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            guard paper != .blank else { return }
            let step: CGFloat = 17
            let columns = min(60, Int(size.width / step) + 1)
            let rows = min(80, Int(size.height / step) + 1)
            let colour = Color(uiColor: UIColor(nnHex: "AFBED3")).opacity(0.55)
            var lines = Path()
            for row in 0..<rows {
                let y = CGFloat(row) * step
                if paper == .dots {
                    for column in 0..<columns {
                        context.fill(Path(ellipseIn: CGRect(x: CGFloat(column) * step, y: y, width: 1.7, height: 1.7)), with: .color(colour))
                    }
                } else { lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y)) }
            }
            if paper == .grid {
                for column in 0..<columns {
                    let x = CGFloat(column) * step
                    lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height))
                }
            }
            context.stroke(lines, with: .color(colour), lineWidth: 0.6)
        }
    }
}


// MARK: - SOURCE: NNPaperUI.swift

import SwiftUI
import UIKit
import PencilKit

private enum NNPaperSizeChoice: String, CaseIterable, Identifiable {
    case letter = "Letter", a4 = "A4", a5 = "A5", legal = "Legal"
    var id: Self { self }
    var points: CGSize {
        switch self {
        case .letter: return CGSize(width: 612, height: 792)
        case .a4: return CGSize(width: 595.28, height: 841.89)
        case .a5: return CGSize(width: 419.53, height: 595.28)
        case .legal: return CGSize(width: 612, height: 1008)
        }
    }
}

/// Drafts paper settings locally. Apply creates exactly one notebook undo step;
/// cancelling does not modify paper, content geometry, or ink.
@MainActor struct NNPaperPicker: View {
    @ObservedObject var store: NNStore
    @Environment(\.dismiss) private var dismiss
    private let sectionID: UUID?
    @State private var paper: NNPaper
    @State private var layout: NNLayout
    @State private var hex: String
    @State private var settings: NNPaperSettings
    init(store: NNStore) {
        self.store = store; sectionID = store.section?.id
        _paper = State(initialValue: store.section?.paper ?? .blank)
        _layout = State(initialValue: store.section?.layout ?? .pages)
        _hex = State(initialValue: store.section?.paperHex ?? "FFFFFF")
        _settings = State(initialValue: store.section?.paperSettings ?? NNPaperSettings())
    }
    var body: some View {
        NeoNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    NeoPicker(NNL("Layout"), selection: $layout) {
                        Text(NNL("Pages")).tag(NNLayout.pages)
                        Text(NNL("Borderless canvas")).tag(NNLayout.canvas)
                    }.neoPickerStyle(.segmented)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(NNPaper.allCases, id: \.self) { option in
                            Button { paper = option } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    NNPaperPreviewSample(paper: option, hex: hex, spacing: settings.spacing)
                                        .frame(height: 106).clipShape(RoundedRectangle(cornerRadius: 9))
                                    HStack {
                                        Text(NNL(option.label)).font(.subheadline.weight(.semibold))
                                        Spacer()
                                        if paper == option { Image(systemName: "checkmark.circle.fill").foregroundStyle(NNTheme.accent) }
                                    }
                                }.padding(9).background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 13))
                                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(paper == option ? NNTheme.accent : NNTheme.separator, lineWidth: paper == option ? 2 : 1))
                            }.accessibilityAddTraits(paper == option ? .isSelected : [])
                        }
                    }
                    if paper != .blank {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack { Text(NNL("Spacing")).font(.headline); Spacer(); Text(settings.spacing, format: .number.precision(.fractionLength(0))).monospacedDigit(); Text(NNL("pt")).foregroundStyle(.secondary) }
                            NeoSlider(value: $settings.spacing, in: 8...72, step: 2).accessibilityLabel(NNL("Paper spacing"))
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(NNL("Paper color")).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 10)], alignment: .leading, spacing: 5) {
                            ForEach(["FFFFFF", "FFFEF4", "F2F5EB", "EDF4FA", "F8EEF2", "252A2E"], id: \.self) { colour in
                                Button { hex = colour } label: {
                                    Circle().fill(Color(uiColor: UIColor(nnHex: colour))).frame(width: 32, height: 32)
                                        .overlay(Circle().stroke(hex == colour ? NNTheme.accent : .gray.opacity(0.35), lineWidth: hex == colour ? 3 : 1))
                                        .frame(width: 40, height: 44)
                                }.accessibilityLabel(NNL("Paper color") + " " + colour)
                            }
                        }
                        NeoColorPicker(NNL("Custom color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: hex)) }, set: { hex = UIColor($0).nnHex }), supportsOpacity: false)
                    }
                    if layout == .pages {
                        VStack(alignment: .leading, spacing: 13) {
                            Text(NNL("Page size")).font(.headline)
                            HStack(spacing: 9) {
                                ForEach(NNPaperSizeChoice.allCases) { choice in
                                    Button {
                                        settings.pageWidth = choice.points.width; settings.pageHeight = choice.points.height
                                    } label: {
                                        Text(NNL(choice.rawValue)).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                            .background(matches(choice) ? NNTheme.selected : NNTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                                    }.accessibilityAddTraits(matches(choice) ? .isSelected : [])
                                }
                            }
                            NeoPicker(NNL("Orientation"), selection: $settings.landscape) {
                                Label(NNL("Portrait"), systemImage: "rectangle.portrait").tag(false)
                                Label(NNL("Landscape"), systemImage: "rectangle").tag(true)
                            }.neoPickerStyle(.segmented)
                        }
                    }
                    Text(NNL("Paper changes preserve your writing and attachments.")).font(.footnote).foregroundStyle(.secondary)
                }.padding(22)
            }.background(NNTheme.background).neoNavigationTitle(NNL("Paper"))
                .neoNavigationBarTitleDisplayMode(.inline)
                .neoToolbar {
                    NeoToolbarItem(placement: .cancellationAction) { Button(NNL("Cancel")) { dismiss() } }
                    NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Apply"), action: apply).disabled(store.preferences.readOnly || sectionID == nil) }
                }
        }.tint(NNTheme.accent).presentationDetents([.large])
    }
    private func matches(_ choice: NNPaperSizeChoice) -> Bool {
        abs(settings.pageWidth - choice.points.width) < 1 && abs(settings.pageHeight - choice.points.height) < 1
    }
    private func apply() {
        guard !store.preferences.readOnly, store.section?.id == sectionID else { dismiss(); return }
        store.editSection { section in
            section.paper = paper; section.paperHex = hex; section.layout = layout
            section.paperSettings = settings
        }
        dismiss()
    }
}

@MainActor private struct NNPaperPreviewSample: View {
    var paper: NNPaper; var hex: String; var spacing: Double
    var body: some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(uiColor: UIColor(nnHex: hex))))
            guard paper != .blank else { return }
            let step = max(4, min(48, spacing.isFinite ? spacing * size.width / 400 : 12))
            let colour = Color(uiColor: UIColor(nnHex: hex == "252A2E" ? "8A99A6" : "A8B9CD")).opacity(0.6)
            let columns = min(120, Int(size.width / step) + 1), rows = min(100, Int(size.height / step) + 1)
            var path = Path()
            for row in 0..<rows {
                let y = CGFloat(row) * step
                if paper == .dots {
                    for column in 0..<columns { context.fill(Path(ellipseIn: CGRect(x: CGFloat(column) * step, y: y, width: 1.5, height: 1.5)), with: .color(colour)) }
                } else { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            }
            if paper == .grid {
                for column in 0..<columns { let x = CGFloat(column) * step; path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            }
            context.stroke(path, with: .color(colour), lineWidth: 0.5)
        }
    }
}

private struct NNPageSidebarItem: Identifiable {
    var id: String; var title: String; var rect: CGRect
}

@MainActor struct NNPagesSidebar: View {
    @ObservedObject var store: NNStore
    var jump: (CGRect) -> Void
    var close: () -> Void
    var showPaper: () -> Void
    @State private var query = ""
    private var items: [NNPageSidebarItem] {
        guard let section = store.section else { return [] }
        if section.layout == .pages {
            return (0..<max(1, min(2_000, section.pageCount))).map {
                NNPageSidebarItem(id: "paper-\($0)", title: NNL("Page") + " \($0 + 1)", rect: NNPageRenderer.pageRect($0, section: section))
            }
        }
        let pages = section.cards.filter { $0.kind == .pdf && $0.rect.isValid }
        if !pages.isEmpty {
            return pages.enumerated().map { index, card in NNPageSidebarItem(id: card.id.uuidString, title: NNL("Page") + " \(index + 1)", rect: card.rect.cgRect) }
        }
        return [NNPageSidebarItem(id: "canvas", title: NNL("Canvas"), rect: NNPageRenderer.bounds(of: section))]
    }
    private var selected: String? {
        guard let viewport = store.section?.ink.viewport else { return nil }
        return items.min { a, b in
            hypot(a.rect.midX - viewport.x, a.rect.midY - viewport.y) < hypot(b.rect.midX - viewport.x, b.rect.midY - viewport.y)
        }?.id
    }
    var body: some View {
        let selectionID = selected
        VStack(spacing: 0) {
            HStack {
                Text(NNL("Pages")).font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "sidebar.right").frame(width: 44, height: 44) }.accessibilityLabel(NNL("Hide pages"))
            }.padding(.horizontal, 14).padding(.top, 8)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(NNL("Page number"), text: $query).keyboardType(.numbersAndPunctuation).font(.subheadline)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel(NNL("Clear search")) }
            }.padding(11).background(NNTheme.surface, in: Capsule()).padding(.horizontal, 12).padding(.bottom, 12)
            ScrollView {
                LazyVStack(spacing: 20) {
                    ForEach(items.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { item in
                        VStack(spacing: 7) {
                            Button { jump(item.rect) } label: {
                                NNPageMiniature(store: store, item: item)
                                    .aspectRatio(max(0.4, min(2, item.rect.width / max(1, item.rect.height))), contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selectionID == item.id ? NNTheme.accent : NNTheme.separator, lineWidth: selectionID == item.id ? 2.5 : 1))
                            }.accessibilityLabel(item.title).accessibilityAddTraits(selectionID == item.id ? .isSelected : [])
                                .overlay(alignment: .topTrailing) {
                                    Button { bookmark(item) } label: {
                                        Image(systemName: isBookmarked(item) ? "bookmark.fill" : "bookmark")
                                            .foregroundStyle(NNTheme.accent).frame(width: 44, height: 44).background(NNTheme.surface, in: Circle())
                                    }.padding(3).disabled(store.preferences.readOnly)
                                        .accessibilityLabel(NNL(isBookmarked(item) ? "Remove bookmark" : "Bookmark page"))
                                }
                            Text(item.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.horizontal, 15).padding(.bottom, 20)
            }
            Divider()
            HStack(spacing: 5) {
                Button(action: showPaper) { Label(NNL("Paper"), systemImage: "doc.text.image").frame(maxWidth: .infinity, minHeight: 48) }
                if store.section?.layout == .pages {
                    Button(action: addPage) { Image(systemName: "doc.badge.plus").frame(width: 44, height: 48) }
                        .disabled(store.preferences.readOnly || (store.section?.pageCount ?? 0) >= 2000).accessibilityLabel(NNL("Add page"))
                }
            }.font(.subheadline.weight(.semibold)).padding(.horizontal, 10)
        }.background(NNTheme.rail).overlay(alignment: .leading) { Rectangle().fill(NNTheme.separator).frame(width: 1) }.tint(NNTheme.accent)
    }
    private func isBookmarked(_ item: NNPageSidebarItem) -> Bool {
        store.section?.bookmarks.contains { abs($0.viewport.x - item.rect.midX) < 1 && abs($0.viewport.y - item.rect.midY) < 1 } == true
    }
    private func bookmark(_ item: NNPageSidebarItem) {
        guard !store.preferences.readOnly else { return }
        let existing = isBookmarked(item)
        store.editSection { section in
            if existing { section.bookmarks.removeAll { abs($0.viewport.x - item.rect.midX) < 1 && abs($0.viewport.y - item.rect.midY) < 1 } }
            else {
                let scale = min(1, min(640 / max(1, item.rect.width), 800 / max(1, item.rect.height)))
                section.bookmarks.append(NNBookmark(name: item.title, viewport: NNViewport(x: item.rect.midX, y: item.rect.midY, scale: scale).sanitized))
            }
        }
    }
    private func addPage() {
        guard let section = store.section, !store.preferences.readOnly, section.pageCount < 2000 else { return }
        let index = section.pageCount
        store.editSection { $0.pageCount += 1 }
        if let current = store.section { jump(NNPageRenderer.pageRect(index, section: current)) }
    }
}

@MainActor private struct NNPageMiniature: View {
    @ObservedObject var store: NNStore
    var item: NNPageSidebarItem
    @State private var image: UIImage?
    private var revision: String {
        guard let section = store.section else { return item.id }
        var hasher = Hasher()
        hasher.combine(section.id); hasher.combine(section.ink.revision); hasher.combine(section.paper.rawValue)
        hasher.combine(section.paperHex); hasher.combine(section.paperSpacing)
        hasher.combine(section.paperSize.width); hasher.combine(section.paperSize.height)
        for card in section.cards where card.rect.cgRect.intersects(item.rect) {
            hasher.combine(card.id); hasher.combine(card.text); hasher.combine(card.rect.x); hasher.combine(card.rect.y)
            hasher.combine(card.rect.width); hasher.combine(card.rect.height); hasher.combine(card.isRevealed)
            hasher.combine(card.fontSize); hasher.combine(card.colorHex); hasher.combine(card.backgroundHex)
            hasher.combine(card.isBold); hasher.combine(card.asset); hasher.combine(card.pdfPage)
        }
        return item.id + ":" + String(hasher.finalize())
    }
    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { ProgressView().controlSize(.mini) }
        }.clipped().accessibilityHidden(true)
            .task(id: revision) {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
                guard !Task.isCancelled else { return }
                image = render()
            }
            .onDisappear { image = nil }
    }
    private func render() -> UIImage? {
        guard let section = store.section, item.rect.width > 0, item.rect.height > 0,
              item.rect.width.isFinite, item.rect.height.isFinite else { return nil }
        let scale = min(256 / item.rect.width, 340 / item.rect.height)
        let size = CGSize(width: max(1, item.rect.width * scale), height: max(1, item.rect.height * scale))
        let camera = NNViewport(x: item.rect.midX, y: item.rect.midY, scale: scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return autoreleasepool {
            let math = NNMathPresentation(section: section)
            return UIGraphicsImageRenderer(size: size, format: format).image { output in
                NNPageRenderer.draw(section: section, cache: store.assetCache, math: math, locale: .current,
                                    context: output.cgContext, viewport: camera, size: size, exporting: true)
                NNInkRenderer.render(state: section.ink, in: output.cgContext, viewport: camera, size: size, rasterScale: 1, paperBounds: section.canvasPaperBounds)
                NNPageRenderer.drawForeground(section: section, context: output.cgContext, viewport: camera, size: size, exporting: true)
            }
        }
    }
}


// MARK: - SOURCE: NNToolDock.swift

import SwiftUI
import UIKit

/// A compact, two-column toolbox. Ink and style controls remain independently
/// scrollable, so small windows never force the canvas below a large inspector.
@MainActor struct NNToolDock: View {
    @ObservedObject var store: NNStore
    var vertical: Bool
    var expanded: Bool
    var toggleExpanded: () -> Void
    var showTools: () -> Void
    var addText: () -> Void
    var insertImage: () -> Void
    var importDocument: () -> Void
    var addTape: () -> Void
    var showAudio: () -> Void
    var toggleRecording: () -> Void
    var isRecording: Bool
    var recordingElapsed: Double
    @State private var showStyle = false
    @State private var secondaryTools = false
    private let primary: [NNTool] = [.pen, .fountainPen, .pencil, .marker, .eraser]
    private let secondary: [NNTool] = [.monoline, .watercolor, .crayon, .bitmapEraser, .line, .rectangle, .ellipse, .arrow]
    private let colors = ["222222", "007AFF", "F03826", "FF9900", "9EEB19", "FFFFFF", "ED22C8", "14B8CC"]

    var body: some View {
        Group {
            if expanded {
                if vertical {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            ScrollView(.vertical, showsIndicators: false) { toolColumn }
                            collapseHandle
                        }.frame(width: 44)
                        Rectangle().fill(NNTheme.separator).frame(width: 1)
                        ScrollView(.vertical, showsIndicators: false) { styleColumn }
                            .frame(width: 44)
                    }.padding(4)
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 0) { toolContents }
                            }
                            collapseHandle
                        }.frame(height: 44)
                        Rectangle().fill(NNTheme.separator).frame(height: 1)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) { styleContents }
                        }.frame(height: 44)
                    }.padding(4)
                }
            } else {
                Button(action: toggleExpanded) {
                    Image(systemName: store.preferences.tool.symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(NNTheme.accent)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(NNL("Expand drawing toolbar"))
                    .padding(4)
            }
        }
        .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(NNTheme.separator.opacity(0.7), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 16, x: 0, y: 5)
        .neoSheet(isPresented: $showStyle) {
            NNBrushPopover(store: store)
                .frame(width: 300)
                
        }
    }

    private var toolColumn: some View { VStack(spacing: 0) { toolContents } }
    private var styleColumn: some View { VStack(spacing: 0) { styleContents } }
    private var collapseHandle: some View {
        icon(vertical ? "chevron.compact.left" : "chevron.compact.up",
             title: "Collapse drawing toolbar", action: toggleExpanded)
    }

    @ViewBuilder private var toolContents: some View {
        ForEach(secondaryTools ? secondary : primary) { tool in
            Button {
                if store.preferences.tool == tool { showStyle = true }
                else { store.selectTool(tool) }
            } label: {
                Image(systemName: tool.symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .frame(width: 38, height: 38)
                    .background(store.preferences.tool == tool ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottom) {
                        if store.preferences.tool == tool {
                            Capsule().fill(NNTheme.accent).frame(width: 18, height: 2).offset(y: -2)
                        }
                    }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(NNL(tool.label))
            .accessibilityAddTraits(store.preferences.tool == tool ? .isSelected : [])
        }
        if !secondaryTools {
            icon("textformat", title: "Add text", action: addText)
            Button { store.selectTool(.lasso) } label: {
                Image(systemName: "lasso").font(.system(size: 21))
                    .frame(width: 38, height: 38)
                    .background(store.preferences.tool == .lasso ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(NNL("Lasso"))
            NeoMenu {
                Button(NNL("Text"), systemImage: "textformat", action: addText)
                Button(NNL("Image from Files"), systemImage: "photo", action: insertImage)
                Button(NNL("Import document"), systemImage: "doc.badge.plus", action: importDocument)
                Button(NNL("Study tape"), systemImage: "rectangle.fill", action: addTape)
            } label: {
                Image(systemName: "plus.circle").font(.system(size: 21)).frame(width: 44, height: 44)
            }.accessibilityLabel(NNL("Insert"))
            icon("play.circle", title: "Recordings", action: showAudio)
        }
        Button(action: toggleRecording) {
            VStack(spacing: 0) {
                Image(systemName: isRecording ? "stop.circle.fill" : "mic")
                    .font(.system(size: 21))
                if isRecording {
                    Text(NNTime.format(recordingElapsed)).font(.system(size: 8, design: .monospaced))
                }
            }.foregroundStyle(isRecording ? Color.red : Color.primary)
                .frame(width: 44, height: 44)
        }.accessibilityLabel(NNL(isRecording ? "Stop recording" : "Record audio"))
        Button { store.selectTool(.navigate) } label: {
            Image(systemName: "hand.draw").font(.system(size: 21))
                .frame(width: 38, height: 38)
                .background(store.preferences.tool == .navigate ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                .frame(width: 44, height: 44)
        }.accessibilityLabel(NNL("Hand"))
        NeoMenu {
            Button(NNL(secondaryTools ? "Writing tools" : "More tools")) { secondaryTools.toggle() }
            Button(NNL("All tools and styles"), systemImage: "slider.horizontal.3", action: showTools)
            Button(NNL("Collapse drawing toolbar"), systemImage: "chevron.compact.left", action: toggleExpanded)
            NeoMenu(NNL("Toolbar position")) {
                ForEach(NNDock.allCases, id: \.self) { dock in
                    Button(NNL(dock.label)) { store.preferences.dock = dock; store.savePreferences() }
                }
            }
        } label: {
            Image(systemName: secondaryTools ? "chevron.up" : "chevron.down")
                .font(.system(size: 14, weight: .medium)).frame(width: 44, height: 44)
        }.accessibilityLabel(NNL("Toolbox options"))
    }

    @ViewBuilder private var styleContents: some View {
        if store.preferences.tool == .eraser || store.preferences.tool == .bitmapEraser {
            styleOption("eraser", tool: .eraser)
            styleOption("eraser.line.dashed", tool: .bitmapEraser)
        } else if store.preferences.tool == .navigate {
            icon("waveform", title: "Recordings", action: showAudio)
            icon("slider.horizontal.3", title: "All tools and styles", action: showTools)
        } else {
            ForEach(colors, id: \.self) { hex in
                Button {
                    store.preferences.colorHex = hex
                    store.savePreferences()
                } label: {
                    ZStack {
                        Circle().fill(Color(uiColor: UIColor(nnHex: hex)))
                            .overlay(Circle().stroke(.gray.opacity(hex == "FFFFFF" ? 0.5 : 0), lineWidth: 1))
                            .frame(width: 24, height: 24)
                        if store.preferences.colorHex.uppercased() == hex {
                            Circle().strokeBorder(NNTheme.accent, lineWidth: 1.5).frame(width: 31, height: 31)
                            Image(systemName: "pencil").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(hex == "222222" || hex == "007AFF" ? Color.white : Color.black)
                        }
                    }.frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(NNL(colorName(hex)))
                    .accessibilityAddTraits(store.preferences.colorHex.uppercased() == hex ? .isSelected : [])
            }
            Rectangle().fill(NNTheme.separator).frame(width: 32, height: 1).padding(.vertical, 3)
            ForEach([1.5, 3.0, 6.0, 12.0], id: \.self) { width in
                Button {
                    store.preferences.width = width
                    store.savePreferences()
                } label: {
                    ZStack {
                        Circle().fill(abs(store.preferences.width - width) < 0.1 ? NNTheme.selected : Color.secondary.opacity(0.10))
                            .frame(width: 31, height: 31)
                        Circle().fill(Color(uiColor: UIColor(nnHex: store.preferences.colorHex)))
                            .frame(width: max(3, width * 1.4), height: max(3, width * 1.4))
                    }.frame(width: 44, height: 44)
                }.accessibilityLabel(NNL("Pen width") + " " + width.formatted())
            }
            Button { showStyle = true } label: {
                NNStrokeSample().stroke(Color.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 29, height: 23).frame(width: 44, height: 44)
            }.accessibilityLabel(NNL("Pen style"))
        }
    }

    private func styleOption(_ symbol: String, tool: NNTool) -> some View {
        Button { store.selectTool(tool) } label: {
            Image(systemName: symbol).font(.system(size: 20))
                .frame(width: 38, height: 38)
                .background(store.preferences.tool == tool ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                .frame(width: 44, height: 44)
        }.accessibilityLabel(NNL(tool.label))
    }
    private func icon(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(NNL(title))
    }
    private func colorName(_ hex: String) -> String {
        switch hex {
        case "222222": return "Black"
        case "007AFF": return "Blue"
        case "F03826": return "Red"
        case "FF9900": return "Orange"
        case "9EEB19": return "Green"
        case "FFFFFF": return "White"
        case "ED22C8": return "Pink"
        default: return "Cyan"
        }
    }
}

struct NNStrokeSample: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.05, y: rect.midY))
        path.addCurve(to: CGPoint(x: rect.maxX - rect.width * 0.05, y: rect.midY),
                      control1: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.minY - rect.height * 0.35),
                      control2: CGPoint(x: rect.minX + rect.width * 0.65, y: rect.maxY + rect.height * 0.35))
        return path
    }
}

@MainActor private struct NNBrushPopover: View {
    @ObservedObject var store: NNStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(NNL(store.preferences.tool.label)).font(.headline)
                NNStrokeSample().stroke(Color(uiColor: UIColor(nnHex: store.preferences.colorHex)).opacity(store.preferences.opacity),
                                         style: StrokeStyle(lineWidth: min(18, store.preferences.width), lineCap: .round))
                    .frame(height: 38).padding(.horizontal, 12)
                NeoColorPicker(NNL("Ink color"), selection: Binding(get: { Color(uiColor: UIColor(nnHex: store.preferences.colorHex)) },
                    set: { store.preferences.colorHex = UIColor($0).nnHex }), supportsOpacity: false)
                HStack { Text(NNL("Width")); Spacer(); Text(store.preferences.width, format: .number.precision(.fractionLength(1))).monospacedDigit() }
                NeoSlider(value: $store.preferences.width, in: 0.5...30, step: 0.5)
                    .accessibilityLabel(NNL("Pen width"))
                HStack { Text(NNL("Opacity")); Spacer(); Text(store.preferences.opacity, format: .percent) }
                NeoSlider(value: $store.preferences.opacity, in: 0.1...1, step: 0.05)
                    .accessibilityLabel(NNL("Ink opacity"))
                NeoToggle(NNL("Ruler"), isOn: $store.preferences.ruler)
            }.padding(20)
        }.frame(maxHeight: 410)
            .onDisappear { store.savePreferences() }
    }
}


// MARK: - SOURCE: NNLayoutPolicy.swift

import Foundation

/// Measured in view points. The editor uses these exact values so the layout
/// invariants can run without SwiftUI, including narrow and occluded windows.
enum NNNotebookLayoutPolicy {
    static func usesInlinePanel(windowWidth: CGFloat) -> Bool {
        windowWidth.isFinite && windowWidth >= 760
    }
    static func panelWidth(windowWidth: CGFloat, transcript: Bool) -> CGFloat {
        guard windowWidth.isFinite, windowWidth > 0 else { return 0 }
        if !usesInlinePanel(windowWidth: windowWidth) { return min(360, max(0, windowWidth - 16)) }
        return transcript ? min(390, max(290, windowWidth * 0.28))
            : min(270, max(205, windowWidth * 0.19))
    }
}

struct NNNotebookControlFrames {
    var dock: CGRect?
    var navigation: CGRect?
    var paperActions: CGRect?
    var expanded = false
    var horizontal = false
    var occupied: [CGRect] { [dock, navigation, paperActions].compactMap { $0 } }

    static func make(safe: CGRect, reserved: [CGRect], expanded: Bool,
                     horizontal: Bool, trailing: Bool) -> NNNotebookControlFrames {
        var result = NNNotebookControlFrames()
        result.horizontal = horizontal
        let size = expanded
            ? (horizontal ? CGSize(width: min(640, safe.width), height: 97)
               : CGSize(width: 97, height: min(550, max(180, safe.height - 64))))
            : CGSize(width: 52, height: 52)
        let target = CGPoint(x: horizontal ? safe.midX : trailing ? safe.maxX : safe.minX,
                             y: horizontal ? safe.minY : safe.midY)
        result.dock = NNOverlayGeometry.place(size, in: safe, avoiding: reserved, toward: target)
            ?? NNOverlayGeometry.place(CGSize(width: 52, height: 52), in: safe, avoiding: reserved, toward: target)
        if let frame = result.dock {
            result.expanded = expanded && (horizontal ? frame.height > 60 : frame.width > 60)
        }
        let obstacles = reserved + [result.dock].compactMap { $0 }
        let bottomTrailing = CGPoint(x: safe.maxX, y: safe.maxY)
        result.navigation = NNOverlayGeometry.place(CGSize(width: 136, height: 52),
            in: safe, avoiding: obstacles, toward: bottomTrailing)
            ?? NNOverlayGeometry.place(CGSize(width: 52, height: 52),
                in: safe, avoiding: obstacles, toward: bottomTrailing)
        // The blank-page shortcuts share the same layout constraints as every
        // other control. A fixed full-width row can cross the dock or a fold.
        // The notebook menu still provides these actions when no row fits.
        let paperWidth = min(420, safe.width)
        if paperWidth.isFinite, paperWidth >= 44 {
            let paperObstacles = obstacles + [result.navigation].compactMap { $0 }
            let bottomCenter = CGPoint(x: safe.midX, y: max(safe.minY + 22, safe.maxY - 70))
            result.paperActions = NNOverlayGeometry.place(CGSize(width: paperWidth, height: 44),
                in: safe, avoiding: paperObstacles, toward: bottomCenter)
        }
        return result
    }
}


// MARK: - SOURCE: NNInterface.swift

import SwiftUI
import UIKit
import PencilKit
import PDFKit
import UniformTypeIdentifiers
import ImageIO

/// Register this view in NeoAppRegistry. The host supplies its NavigationStack.
@MainActor struct NeoNotesApp: View {
    @ObservedObject var context: NeoAppContext
    var runtime: NeoNotesRuntime?
    init(context: NeoAppContext, runtime: NeoNotesRuntime? = nil) {
        self.context = context; self.runtime = runtime
    }
    var body: some View {
        NNRootView(context: context, runtime: runtime).id(ObjectIdentifier(context))
    }
}

@MainActor private struct NNRootView: View {
    @ObservedObject var context: NeoAppContext
    @StateObject private var store: NNStore
    @StateObject private var runtime: NeoNotesRuntime
    @StateObject private var audio: NNAudioController
    @State private var showLibraryTranscript = false
    @Environment(\.scenePhase) private var scenePhase
    init(context: NeoAppContext, runtime: NeoNotesRuntime?) {
        self.context = context
        let store = NNStore(context: context), runtime = runtime ?? NeoNotesRuntime.forContext(context)
        _store = StateObject(wrappedValue: store)
        _runtime = StateObject(wrappedValue: runtime)
        _audio = StateObject(wrappedValue: NNAudioController(store: store, runtime: runtime))
    }
    var body: some View {
        Group {
            if store.notebook != nil {
                NNEditorView(store: store, audio: audio).id(store.notebook?.id)
            } else { libraryLayout }
        }
        .neoAppRoot(store.notebook == nil)
        .neoNavigationChromeHidden(store.notebook != nil)
        .tint(NNTheme.accent)
        .neoNavigationTitle(store.notebook?.title ?? NNL("Neo Notes"))
        .neoNavigationBarTitleDisplayMode(.inline)
        .task { store.start() }
        .onChange(of: context.documentRevision) { _, _ in store.reloadImports() }
        .onChange(of: store.notebook?.id) { _, id in
            if id == nil, hasAudioSession { showLibraryTranscript = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                audio.stopAll(); _ = store.flush(); store.assetCache.clear(); store.libraryPreviews.clear()
            }
        }
        .onReceive(runtime.$microphoneRevocation) { _ in audio.stopRecording() }
        .onDisappear { audio.shutdown(); store.stop(); store.assetCache.clear() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            store.releaseRecreatableMemory()
        }
        .overlay(alignment: .top) {
            if let message = store.error ?? store.notice {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: store.error == nil ? "info.circle" : "exclamationmark.circle")
                    Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { store.error = nil; store.notice = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.accessibilityLabel(NNL("Dismiss"))
                }.padding(14).background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(NNTheme.separator, lineWidth: 1))
                    .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
                    .padding(12).frame(maxWidth: 650)
            }
        }
        .overlay { if store.busy { ProgressView(NNL("Importing…")).padding(24).background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 18)) } }
    }

    private var hasAudioSession: Bool {
        audio.originNotebookID != nil || audio.recordingID != nil || audio.pendingRecordingURL != nil
            || !audio.liveSegments.isEmpty || audio.isWorking
    }
    private var libraryLayout: some View {
        GeometryReader { proxy in
            let inline = NNNotebookLayoutPolicy.usesInlinePanel(windowWidth: proxy.size.width)
            let width = NNNotebookLayoutPolicy.panelWidth(windowWidth: proxy.size.width, transcript: true)
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    NNLibraryView(store: store, protectedNotebookID: audio.protectedNotebookID)
                    if showLibraryTranscript && inline {
                        Rectangle().fill(NNTheme.separator).frame(width: 1)
                        libraryTranscript.frame(width: width)
                    }
                }
                if showLibraryTranscript && !inline {
                    libraryTranscript.frame(width: width)
                        .background(NNTheme.background)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.15), radius: 20, x: -5)
                        .padding(8)
                }
                if hasAudioSession && !showLibraryTranscript {
                    let safe = NNReservedLayout.safeRect(size: proxy.size, insets: proxy.safeAreaInsets)
                    let reserved = NNReservedLayout.regions(in: proxy)
                    if let frame = NNOverlayGeometry.place(CGSize(width: min(260, safe.width), height: 52),
                        in: safe, avoiding: reserved, toward: CGPoint(x: safe.maxX, y: safe.maxY)) {
                        HStack(spacing: 0) {
                            Button { showLibraryTranscript = true } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "captions.bubble")
                                    Text(NNL("Live transcript")).font(.subheadline.weight(.medium)).lineLimit(1)
                                    if audio.recordingID != nil {
                                        Text(NNTime.format(audio.elapsed)).font(.caption.monospacedDigit()).foregroundStyle(.red)
                                    }
                                }.frame(maxWidth: .infinity, minHeight: 44)
                            }.accessibilityLabel(NNL("Live transcript"))
                            if audio.recordingID != nil {
                                Button { audio.stopRecording() } label: {
                                    Image(systemName: "stop.circle.fill").foregroundStyle(.red).frame(width: 44, height: 44)
                                }.accessibilityLabel(NNL("Stop recording"))
                            }
                        }.padding(4).background(NNTheme.surface, in: Capsule())
                            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
        }
    }
    private var libraryTranscript: some View {
        VStack(spacing: 0) {
            if let id = audio.originNotebookID {
                Button { store.open(id) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "doc.text")
                        Text(store.library.notebooks.first(where: { $0.id == id })?.title ?? NNL("Open notebook"))
                            .font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                    }.padding(.horizontal, 18).frame(minHeight: 44)
                }.accessibilityLabel(NNL("Open notebook"))
                Divider()
            }
            NNAudioSidebar(store: store, audio: audio, jump: { viewport in
                if store.notebook == nil, let id = audio.originNotebookID { store.open(id) }
                store.editSection(recordUndo: false) { $0.ink.viewport = viewport }
            }, close: { showLibraryTranscript = false })
        }.background(NNTheme.background)
    }
}

@MainActor private struct NNEditorView: View {
    @State private var previousPencilTool: NNTool = .pen
    @ObservedObject var store: NNStore
    @ObservedObject var audio: NNAudioController
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var scenePhase
    @State private var command: NNCanvasCommand?
    @State private var selectedCard: UUID?
    @State private var editingCard: NNCard?
    @State private var showTools = false
    @State private var showSections = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var showAudio = false
    @State private var showImporter = false
    @State private var showImageImporter = false
    @State private var showBookmarks = false
    @State private var showRename = false
    @State private var nameDraft = ""
    @State private var shareURL: NNShareItem?
    @State private var canvasSize = CGSize(width: 1024, height: 768)
    @State private var recognition = NNRecognitionService()
    @State private var recognitionTask: Task<Void, Never>?
    @State private var recognizing = false
    @State private var dragOriginal: NNRect?
    @State private var canvasController = NNCanvasController()
    @State private var expandedDock: Bool?
    @State private var recognitionGeneration = UUID()
    @State private var sidePanel: NNEditorSidePanel?
    @State private var showPaper = false
    @State private var denseCanvas = false

    var body: some View {
        editorLayout
        .background(NNTheme.background)
        
        .ignoresSafeArea(.container, edges: .bottom)
        .statusBarHidden(store.preferences.immersiveCanvas)
        .neoSheet(isPresented: $showTools) {
            NNToolsSheet(store: store).frame(minWidth: 300, idealWidth: 350, maxWidth: 400, minHeight: 420, idealHeight: 550)
                
        }
        .neoSheet(isPresented: $showPaper) { NNPaperPicker(store: store).presentationDetents([.large]) }
        .neoSheet(isPresented: $showSettings) { NNSettingsSheet(store: store).presentationDetents([.large]) }
        .neoSheet(isPresented: $showSections) {
            NNSectionsSheet(store: store, beforeSwitch: prepareToSwitchSection, protectedSectionID: audio.recordingSectionID)
                .presentationDetents([.medium, .large])
        }
        .neoSheet(isPresented: $showSearch) { NNFindSheet(store: store, jump: { card in showSearch = false; selectedCard = card.id; command = NNCanvasCommand(.fitRect(card.rect.cgRect.insetBy(dx: -30, dy: -30))) }) }
        .neoSheet(isPresented: $showBookmarks) { NNBookmarksSheet(store: store, jump: { viewport in command = NNCanvasCommand(.goTo(viewport)); showBookmarks = false }) }
        .neoSheet(isPresented: $showAudio) { NNAudioWorkspaceSheet(store: store, audio: audio, jump: { command = NNCanvasCommand(.goTo($0)) }).presentationDetents([.medium, .large]) }
        .neoSheet(item: $editingCard) { card in
            NNCardEditor(card: card, isExisting: store.section?.cards.contains(where: { $0.id == card.id }) == true, section: store.section,
                         save: saveCard, delete: { id in store.editSection { $0.cards.removeAll { $0.id == id } }; selectedCard = nil })
        }
        .neoSheet(item: $shareURL, onDismiss: { }) { item in
            NNShareSheet(url: item.url) { NNTemporaryFiles.remove(item.url); shareURL = nil }
        }
        .neoSheet(isPresented: $showRename) {
            NeoNavigationStack {
                VStack(alignment: .leading, spacing: 18) {
                    TextField(NNL("Title"), text: $nameDraft).textFieldStyle(NeoTextFieldStyle())
                        .font(.title3).submitLabel(.done).onSubmit { renameNotebook() }
                    Spacer()
                }.padding(24).neoNavigationTitle(NNL("Rename notebook"))
                    .neoToolbar {
                        NeoToolbarItem(placement: .cancellationAction) { Button(NNL("Cancel")) { showRename = false } }
                        NeoToolbarItem(placement: .confirmationAction) { Button(NNL("Save")) { renameNotebook() } }
                    }
            }.presentationDetents([.height(220)])
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: NNImportTypes.documents, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await store.importFile(url, intoCurrentSection: true) } }
            else if case .failure(let error) = result { store.fail(error) }
        }
        .fileImporter(isPresented: $showImageImporter, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { insertImage(url) }
            else if case .failure(let error) = result { store.fail(error) }
        }
        .neoFileDrop(isEnabled: !store.preferences.readOnly && !store.busy && !presentsEditorModal,
                     allowedContentTypes: NNImportTypes.documents) { urls in
            guard prepareToSwitchSection() else { return }
            for url in urls { await store.importFile(url, intoCurrentSection: true) }
        }
        .onChange(of: store.section?.id) { _, _ in selectedCard = nil; cancelRecognition(); denseCanvas = false }
        .onChange(of: scenePhase) { _, phase in if phase == .background { canvasController.flush(); cancelRecognition(); _ = store.flush() } }
        .onAppear { if audio.recordingID != nil { sidePanel = .transcript } }
        .onDisappear { canvasController.flush(); cancelRecognition(); audio.stopPlayback(); _ = store.flush(); if let url = shareURL?.url { NNTemporaryFiles.remove(url) } }
        .neoCommands([
            NeoCommand(id: "notes.editor.save", title: NNL("Save"), key: "s", modifiers: .command,
                       isEnabled: !presentsEditorModal,
                       action: { canvasController.flush(); _ = store.flush() }),
            NeoCommand(id: "notes.editor.search", title: NNL("Find in section"), key: "f", modifiers: .command,
                       isEnabled: !presentsEditorModal,
                       action: { canvasController.flush(); showSearch = true }),
            NeoCommand(id: "notes.editor.close", title: NNL("Back to notebooks"), key: "w", modifiers: .command,
                       isEnabled: !presentsEditorModal,
                       action: { if prepareToNavigate() { store.close() } })
        ])
    }

    private var presentsEditorModal: Bool {
        showTools || showPaper || showSettings || showSections || showSearch || showBookmarks
            || showAudio || showRename || showImporter || showImageImporter || editingCard != nil || shareURL != nil
    }

    private var editorLayout: some View {
        GeometryReader { outer in
            let inlinePanel = NNNotebookLayoutPolicy.usesInlinePanel(windowWidth: outer.size.width)
            let panelWidth = NNNotebookLayoutPolicy.panelWidth(windowWidth: outer.size.width, transcript: sidePanel == .transcript)
            VStack(spacing: 0) {
                editorHeader(compact: outer.size.width < 700)
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        if let section = store.section { editorSurface(section) }
                        if inlinePanel, sidePanel != nil {
                            Rectangle().fill(NNTheme.separator).frame(width: 1)
                            editorSidePanel.frame(width: panelWidth)
                        }
                    }
                    if !inlinePanel, sidePanel != nil {
                        editorSidePanel
                            .frame(width: panelWidth)
                            .background(NNTheme.background)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .shadow(color: .black.opacity(0.17), radius: 20, x: -5)
                            .padding(8)
                    }
                }
            }
        }
    }

    @ViewBuilder private var editorSidePanel: some View {
        if sidePanel == .transcript {
            NNAudioSidebar(store: store, audio: audio,
                           jump: { command = NNCanvasCommand(.goTo($0)) },
                           close: { sidePanel = nil })
        } else if sidePanel == .pages {
            NNPagesSidebar(store: store,
                           jump: { command = NNCanvasCommand(.fitRect($0.insetBy(dx: -12, dy: -12))) },
                           close: { sidePanel = nil },
                           showPaper: { showPaper = true })
        }
    }

    private func editorHeader(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 4) {
            HStack(spacing: 10) {
                Button {
                    if prepareToNavigate() { store.close() }
                } label: {
                    Image(systemName: "arrow.left").font(.system(size: 19))
                        .frame(width: 44, height: 44)
                        .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                        .shadow(color: .black.opacity(0.07), radius: 8, y: 3)
                }.accessibilityLabel(NNL("Back to notebooks"))
                if compact { titleButton.font(.headline) }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    headerButton("arrow.uturn.backward", label: "Undo", enabled: store.undoAvailable && !store.preferences.readOnly, action: undo)
                    if !compact {
                        headerButton("arrow.uturn.forward", label: "Redo", enabled: store.redoAvailable && !store.preferences.readOnly, action: redo)
                        NeoMenu {
                            Button(NNL("Export entire section as PDF")) { exportPDF(whole: true) }
                            Button(NNL("Export current view as PDF")) { exportPDF(whole: false) }
                            Button(NNL("Export editable notebook")) { exportEditable() }
                        } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                            .accessibilityLabel(NNL("Share"))
                    }
                    NeoMenu { notebookActions } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 44, height: 44)
                    }.accessibilityLabel(NNL("Notebook actions"))
                    headerButton("captions.bubble", label: "Live transcript", selected: sidePanel == .transcript) {
                        sidePanel = sidePanel == .transcript ? nil : .transcript
                    }
                    headerButton("rectangle.stack", label: "Pages", selected: sidePanel == .pages) {
                        sidePanel = sidePanel == .pages ? nil : .pages
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 5)
                .background(NNTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
            }
            if !compact {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    titleButton.font(.system(size: 25, weight: .heavy, design: .rounded))
                    NeoMenu {
                        ForEach(store.notebook?.sections ?? []) { section in
                            Button(section.title) {
                                canvasController.flush(); cancelRecognition()
                                store.selectSection(section.id)
                            }
                        }
                        Button(NNL("New section"), systemImage: "plus") {
                            canvasController.flush(); store.addSection()
                        }.disabled(store.preferences.readOnly)
                        Button(NNL("Manage sections")) { showSections = true }
                    } label: {
                        Label(store.section?.title ?? "", systemImage: "chevron.down")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.accessibilityLabel(NNL("Sections"))
                    Spacer()
                    if audio.recordingID != nil {
                        Button { sidePanel = .transcript } label: {
                            Label(NNTime.format(audio.elapsed), systemImage: "record.circle.fill")
                                .font(.caption.monospacedDigit()).foregroundStyle(.red)
                        }.accessibilityLabel(NNL("Recording"))
                    }
                }.padding(.leading, 2).padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, compact ? 8 : 5)
        .background(NNTheme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(NNTheme.separator).frame(height: 1) }
    }

    private var titleButton: some View {
        Button {
            nameDraft = store.notebook?.title ?? ""; showRename = true
        } label: {
            Text(store.notebook?.title ?? NNL("Note")).foregroundStyle(.primary).lineLimit(1)
                .minimumScaleFactor(0.7)
        }.accessibilityLabel(NNL("Rename notebook"))
    }
    private func headerButton(_ symbol: String, label: String, enabled: Bool = true,
                              selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20))
                .frame(width: 38, height: 36)
                .background(selected ? NNTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                .frame(width: 44, height: 44)
        }.disabled(!enabled).accessibilityLabel(NNL(label))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func editorSurface(_ section: NNSection) -> some View {
        GeometryReader { proxy in
            let regions = NNReservedLayout.regions(in: proxy)
            let safe = NNReservedLayout.safeRect(size: proxy.size, insets: proxy.safeAreaInsets)
            let horizontal = store.preferences.dock == .top
            let expanded = expandedDock ?? true
            let frames = NNNotebookControlFrames.make(safe: safe, reserved: regions,
                expanded: expanded, horizontal: horizontal, trailing: store.preferences.dock == .trailing)
            let dockFrame = frames.dock
            let navigationFrame = frames.navigation
            ZStack(alignment: .topLeading) {
                canvas(section, math: NNMathPresentation(section: section))
                if let card = section.cards.first(where: { $0.id == selectedCard }),
                   !store.preferences.readOnly, !card.isLocked, !card.automatic {
                    cardHandle(card, section: section, size: proxy.size, safe: safe,
                               avoiding: regions + [dockFrame, navigationFrame].compactMap { $0 })
                }
                if !store.preferences.readOnly, let frame = dockFrame {
                    NNToolDock(store: store, vertical: !horizontal,
                               expanded: frames.expanded,
                               toggleExpanded: { expandedDock = !frames.expanded },
                               showTools: { showTools = true }, addText: { newCard(.text) },
                               insertImage: { showImageImporter = true },
                               importDocument: { canvasController.flush(); showImporter = true },
                               addTape: newTape,
                               showAudio: { sidePanel = .transcript },
                               toggleRecording: toggleRecording,
                               isRecording: audio.recordingID != nil, recordingElapsed: audio.elapsed)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                if let frame = navigationFrame {
                    navigationPill(section, originOnly: frame.width < 100)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                if section.ink.records.isEmpty && section.cards.isEmpty && !store.preferences.readOnly,
                   !dynamicType.isAccessibilitySize,
                   let frame = frames.paperActions {
                    quickPaperActions.frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                if denseCanvas {
                    Text(NNL("Adjust zoom to edit existing ink"))
                        .font(.caption).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(NNTheme.surface, in: Capsule())
                        .position(x: proxy.size.width / 2, y: 22)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            .onAppear { canvasSize = proxy.size }
            .onChange(of: proxy.size) { _, size in canvasSize = size }
        }
    }

    private var quickPaperActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                Button { store.editSection { $0.paper = .ruled } } label: { Label(NNL("Rule"), systemImage: "line.3.horizontal") }
                Button { store.editSection { $0.paper = .grid } } label: { Label(NNL("Grid"), systemImage: "square.grid.3x3") }
                Button { store.editSection { $0.paper = .dots } } label: { Label(NNL("Dot"), systemImage: "circle.grid.3x3") }
                Rectangle().fill(NNTheme.separator).frame(width: 1, height: 24)
                Button { showImporter = true } label: { Label(NNL("Import"), systemImage: "square.and.arrow.down") }
                Button { showPaper = true } label: { Label(NNL("Paper"), systemImage: "doc") }
            }.font(.callout.weight(.medium)).foregroundStyle(Color(uiColor: .secondaryLabel))
                .padding(.horizontal, 20).frame(minHeight: 44)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func toggleRecording() {
        if audio.recordingID != nil { audio.stopRecording() }
        else { sidePanel = .transcript; Task { await audio.start() } }
    }
    private func renameNotebook() {
        let value = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { store.edit { $0.title = String(value.prefix(200)) } }
        showRename = false
    }
    private func undo() { canvasController.flush(); cancelRecognition(); store.undo() }
    private func redo() { canvasController.flush(); cancelRecognition(); store.redo() }
    private func setImmersive(_ value: Bool) {
        canvasController.flush(); store.preferences.immersiveCanvas = value; store.savePreferences()
    }
    private func prepareToSwitchSection() -> Bool {
        canvasController.flush(); cancelRecognition(); return store.flush()
    }

    @ViewBuilder private var insertActions: some View {
        Button(NNL("Text"), systemImage: "textformat") { newCard(.text) }
        Button(NNL("Image from Files"), systemImage: "photo") { showImageImporter = true }
        Button(NNL("Import document"), systemImage: "doc.badge.plus") { if prepareToSwitchSection() { showImporter = true } }
        Button(NNL("Study tape"), systemImage: "rectangle.fill") { newTape() }
        if store.section?.layout == .pages {
            Button(NNL("Add page"), systemImage: "doc.badge.plus") { store.editSection { $0.pageCount = min(2000, $0.pageCount + 1) } }
        }
    }

    @ViewBuilder private var notebookActions: some View {
        Section {
            Button(NNL("Sections"), systemImage: "square.stack") { showSections = true }
            Button(NNL("Back to notebooks"), systemImage: "square.grid.2x2") { if prepareToNavigate() { store.close() } }
        } header: { Text(store.section?.title ?? NNL("Sections")) }
        Divider()
        Button(NNL("Undo"), systemImage: "arrow.uturn.backward") { undo() }
            .disabled(!store.undoAvailable || store.preferences.readOnly)
        Button(NNL("Redo"), systemImage: "arrow.uturn.forward") { redo() }
            .disabled(!store.redoAvailable || store.preferences.readOnly)
        NeoMenu(NNL("Insert")) { insertActions }.disabled(store.preferences.readOnly)
        Button(NNL("Tools and styles"), systemImage: "pencil.tip") { showTools = true }
        Button(NNL("Find in section"), systemImage: "magnifyingglass") { showSearch = true }
        Button(NNL("Bookmarks"), systemImage: "bookmark") { showBookmarks = true }
        Button(NNL("Recordings"), systemImage: "waveform") { sidePanel = .transcript }
        if audio.recordingID != nil {
            Button(NNL("Stop recording"), systemImage: "stop.circle.fill", role: .destructive) { audio.stopRecording() }
        }
        if let section = store.section {
            NeoMenu(NNL("Canvas view")) { navigationActions(section) }
        }
        Button(NNL(store.preferences.immersiveCanvas ? "Exit full screen" : "Full-screen canvas"),
               systemImage: store.preferences.immersiveCanvas ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
            setImmersive(!store.preferences.immersiveCanvas)
        }
        Divider()
        Button(NNL("Export entire section as PDF"), systemImage: "square.and.arrow.up") { exportPDF(whole: true) }
        Button(NNL("Export current view as PDF"), systemImage: "viewfinder") { exportPDF(whole: false) }
        Button(NNL("Export editable notebook"), systemImage: "doc.zipper") { exportEditable() }
        Divider()
        Button(NNL("Rename notebook"), systemImage: "pencil") { nameDraft = store.notebook?.title ?? ""; showRename = true }
        Button(NNL("Paper"), systemImage: "doc") { showPaper = true }
        Button(NNL("Notebook settings"), systemImage: "slider.horizontal.3") { showSettings = true }
        Button(NNL("Clear ink"), systemImage: "eraser", role: .destructive) { canvasController.flush(); command = NNCanvasCommand(.clear) }.disabled(store.preferences.readOnly)
    }
    private func togglePencilEraser() {
        guard !store.preferences.readOnly else { return }
        if store.preferences.tool == .eraser || store.preferences.tool == .bitmapEraser {
            store.selectTool(previousPencilTool)
        } else {
            previousPencilTool = store.preferences.tool
            store.selectTool(.eraser)
        }
    }

    private func handlePencilSqueeze() {
        switch store.preferences.squeezeAction {
        case .eraser: togglePencilEraser()
        case .tools: showTools = true
        case .undo: undo()
        case .none: break
        }
    }

    private func canvas(_ section: NNSection, math: NNMathPresentation) -> some View {
        let id = section.id
        let p = store.preferences
        return NNCanvasView(
            state: Binding(get: { store.notebook?.sections.first(where: { $0.id == id })?.ink ?? section.ink }, set: { state in
                guard store.section?.id == id else { return }
                store.replaceInk(state, recording: audio.recordingCue)
            }),
            style: NNCanvasStyle(tool: p.tool, color: UIColor(nnHex: p.colorHex), width: p.width, opacity: p.opacity,
                                 fingerDrawing: p.fingerDrawing, ruler: p.ruler, readOnly: p.readOnly, cleanupMode: p.cleanupMode,
                                 paperBounds: section.canvasPaperBounds),
            command: command,
            drawBackground: { context, viewport, size in
                NNPageRenderer.draw(section: section, cache: store.assetCache, math: math, locale: locale,
                                    context: context, viewport: viewport, size: size, selectedCard: selectedCard)
            },
            onWorldTap: { point in guard store.section?.id == id else { return }; tappedWorld(point) },
            onPointerWorldTap: { point in
                guard store.section?.id == id else { return }
                if store.section?.cards.contains(where: { $0.rect.cgRect.contains(point) }) == true {
                    store.selectTool(.navigate)
                    tappedWorld(point)
                } else { selectedCard = nil }
            },
            onDrawingSettled: { strokes, viewport, size in
                guard store.section?.id == id, store.section?.automaticMath == true, !store.preferences.readOnly else { return }
                recognize(strokes, viewport: viewport, size: size, sectionID: id, manual: false)
            },
            onHistoryChanged: { _, _ in },
            onPencilDoubleTap: { togglePencilEraser() },
            onPencilSqueeze: { handlePencilSqueeze() },
            onUndoRequested: { cancelRecognition(); store.undo() },
            onRedoRequested: { cancelRecognition(); store.redo() },
            drawForeground: { context, viewport, size in NNPageRenderer.drawForeground(section: section, context: context, viewport: viewport, size: size) },
            controller: canvasController,
            onRenderingModeChanged: { denseCanvas = $0 }
        ).id(id)
        .accessibilityLabel(NNL("Notebook canvas"))
        .accessibilityHint(NNL("Use the hand tool to navigate. Pinch to zoom. Use the content list to access text and documents."))
    }
    @ViewBuilder private func navigationActions(_ section: NNSection) -> some View {
        Button(NNL("Return to origin"), systemImage: "location.north.line") { command = NNCanvasCommand(.home) }
        Button(NNL("Fit all content"), systemImage: "arrow.up.left.and.arrow.down.right") { command = NNCanvasCommand(.fitRect(NNPageRenderer.bounds(of: section))) }
        Button(NNL("Zoom out"), systemImage: "minus.magnifyingglass") { command = NNCanvasCommand(.zoomOut) }
        Button(NNL("Zoom in"), systemImage: "plus.magnifyingglass") { command = NNCanvasCommand(.zoomIn) }
        Button(NNL("Bookmarks"), systemImage: "bookmark") { showBookmarks = true }
    }

    private func navigationPill(_ section: NNSection, originOnly: Bool) -> some View {
        HStack(spacing: 0) {
            Button { command = NNCanvasCommand(.home) } label: { Image(systemName: "location.north.line").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel(NNL("Return to origin"))
            if !originOnly {
                NeoMenu { navigationActions(section) } label: {
                    HStack(spacing: 4) {
                        Text(section.ink.viewport.scale, format: .percent.precision(.fractionLength(0...1)))
                            .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.frame(width: 84, height: 44)
                }.accessibilityLabel(NNL("Canvas view"))
            }
        }.padding(4).background(NNTheme.surface, in: Capsule()).shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }

    private var audioPill: some View {
        Button { showAudio = true } label: {
            HStack(spacing: 6) {
                Image(systemName: audio.pendingRecordingURL != nil ? "exclamationmark.circle.fill" : audio.recordingID != nil ? "mic.fill" : "waveform")
                if audio.isFinalizing || audio.transcribingClipID != nil {
                    ProgressView().controlSize(.mini)
                } else if audio.pendingRecordingURL == nil {
                    Text(NNTime.format(audio.recordingID != nil ? audio.elapsed : audio.playbackTime))
                        .font(.caption.monospacedDigit()).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(audio.pendingRecordingURL != nil ? Color.orange : audio.recordingID != nil ? Color.red : Color.primary)
        }.padding(4).background(NNTheme.surface, in: Capsule())
            .accessibilityLabel(NNL(audio.pendingRecordingURL != nil ? "Unsaved recording" :
                audio.recordingID != nil ? "Recording" : audio.isFinalizing ? "Finishing transcript…" :
                audio.transcribingClipID != nil ? "Transcribing on this device…" : "Recordings"))
    }
    private var statusPill: some View {
        HStack(spacing: 5) {
            if recognizing { ProgressView().controlSize(.mini) }
            else { Image(systemName: store.hasUnsavedChanges ? "circle.dotted" : "checkmark.circle") }
            Text(NNL(recognizing ? "Reading ink…" : store.hasUnsavedChanges ? "Saving…" : "Saved"))
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 8).background(NNTheme.surface, in: Capsule()).allowsHitTesting(false)
    }
    @ViewBuilder private func cardHandle(_ card: NNCard, section: NNSection, size: CGSize,
                                         safe: CGRect, avoiding regions: [CGRect]) -> some View {
        let rect = section.ink.viewport.screenRect(x: card.rect.x, y: card.rect.y, width: card.rect.width, height: card.rect.height, in: size)
        if let frame = NNOverlayGeometry.place(CGSize(width: 140, height: 52), in: safe, avoiding: regions,
                                                toward: CGPoint(x: rect.midX, y: max(safe.minY, rect.minY - 30))) {
            HStack(spacing: 0) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").frame(width: 44, height: 44).contentShape(Rectangle())
                    .gesture(DragGesture().onChanged { value in
                        if dragOriginal == nil { dragOriginal = card.rect; store.beginCoalescedEdit() }
                        guard let initial = dragOriginal else { return }
                        let scale = max(NNViewport.minimumScale, section.ink.viewport.scale)
                        store.editSection(recordUndo: false) { s in
                            if let index = s.cards.firstIndex(where: { $0.id == card.id }) {
                                s.cards[index].rect.x = max(-1e12, min(1e12, initial.x + value.translation.width / scale))
                                s.cards[index].rect.y = max(-1e12, min(1e12, initial.y + value.translation.height / scale))
                            }
                        }
                    }.onEnded { _ in store.endCoalescedEdit(); dragOriginal = nil })
                    .accessibilityLabel(NNL("Move object"))
                Button { editingCard = store.section?.cards.first(where: { $0.id == card.id }) } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel(NNL("Edit object"))
                Button { selectedCard = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel(NNL("Deselect"))
            }.padding(4).background(NNTheme.surface, in: Capsule()).shadow(radius: 4)
            .position(x: frame.midX, y: frame.midY)
        }
    }
    private func tappedWorld(_ point: CGPoint) {
        guard let section = store.section,
              store.preferences.tool == .navigate || store.preferences.tool == .lasso else { return }
        let hit = section.cards.reversed().first { $0.rect.cgRect.contains(point) }
        if let hit, hit.kind == .tape {
            if !store.preferences.readOnly {
                if selectedCard == hit.id { editingCard = hit }
                else { store.editSection { s in if let i = s.cards.firstIndex(where: { $0.id == hit.id }) { s.cards[i].isRevealed.toggle() } } }
                selectedCard = hit.id
            }
        } else if let hit {
            if store.preferences.readOnly { return }
            if selectedCard == hit.id { editingCard = hit }
            selectedCard = hit.id
        } else { selectedCard = nil }
    }
    private func newCard(_ kind: NNCardKind) {
        guard let section = store.section, !store.preferences.readOnly else { return }
        let camera = section.ink.viewport, scale = camera.scale
        editingCard = NNCard(kind: kind, rect: NNRect(x: camera.x - 180 / scale, y: camera.y - 70 / scale, width: 360 / scale, height: 140 / scale),
                             text: kind == .math ? "" : "", fontSize: 20 / scale,
                             backgroundHex: kind == .math ? "F1EFFF" : "FFFFFF")
    }
    private func newTape() {
        guard let s = store.section else { return }
        let scale = s.ink.viewport.scale
        let card = NNCard(kind: .tape, rect: NNRect(x: s.ink.viewport.x - 140 / scale, y: s.ink.viewport.y - 22 / scale, width: 280 / scale, height: 44 / scale), backgroundHex: "F3DE82")
        store.editSection { $0.cards.append(card) }; selectedCard = card.id; store.preferences.tool = .navigate
    }
    private func saveCard(_ card: NNCard) {
        var card = card
        if card.automatic {
            card.recognizedUsing = "User correction"
            card.recognitionConfidence = nil
        }
        if let cue = audio.recordingCue { card.recordingID = cue.0; card.recordingTime = cue.1 }
        store.editSection { section in
            if let i = section.cards.firstIndex(where: { $0.id == card.id }) { section.cards[i] = card }
            else { section.cards.append(card) }
        }
        selectedCard = card.id; store.preferences.tool = .navigate; store.savePreferences()
    }
    private func cancelRecognition() {
        recognitionGeneration = UUID()
        recognitionTask?.cancel(); recognitionTask = nil; recognition.cancel(); recognizing = false
    }
    private func prepareToNavigate() -> Bool {
        canvasController.flush(); cancelRecognition(); audio.stopPlayback()
        return store.flush()
    }
    private func exportEditable() {
        guard prepareToNavigate() else { return }
        do { shareURL = NNShareItem(url: try store.exportBackup()) } catch { store.fail(error) }
    }
    private func recognize(_ strokes: [PKStroke], viewport: NNViewport, size: CGSize, sectionID: UUID, manual: Bool) {
        cancelRecognition()
        let generation = recognitionGeneration
        let capturedInk = store.section?.ink.records
        recognitionTask = Task {
            if !manual { do { try await Task.sleep(for: .milliseconds(850)) } catch { return } }
            guard !Task.isCancelled, store.section?.id == sectionID else { return }
            recognizing = true
            defer { if generation == recognitionGeneration { recognizing = false } }
            do {
                let languages = locale.language.languageCode?.identifier == "fr" ? ["fr-CA", "en-US"] : ["en-US", "fr-CA"]
                let lines = try await recognition.recognizeLines(strokes, preferredLanguages: languages, onlyCalculations: !manual)
                guard !Task.isCancelled, store.section?.id == sectionID, store.section?.ink.records == capturedInk,
                      !store.preferences.readOnly, manual || store.section?.automaticMath == true else { return }
                var cards: [NNCard] = []
                for line in lines {
                    let source = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !source.contains("\n"), NNMathPresentation.isMathCandidate(source) || line.method == "Unrecognized" else { continue }
                    let origin = viewport.worldPoint(from: line.bounds.origin, in: size)
                    let inkBounds = NNRect(x: origin.x, y: origin.y, width: max(1, line.bounds.width) / viewport.scale, height: max(1, line.bounds.height) / viewport.scale)
                    if store.section?.cards.contains(where: {
                        (!$0.automatic || $0.recognizedUsing == "User correction")
                            && $0.sourceInkBounds?.cgRect.intersects(inkBounds.cgRect) == true
                    }) == true { continue }
                    let anchor = viewport.worldPoint(from: CGPoint(x: line.bounds.maxX + 10, y: line.bounds.minY), in: size)
                    let card = NNCard(kind: .math,
                                      rect: NNRect(x: anchor.x, y: anchor.y, width: 220 / viewport.scale, height: max(40, line.bounds.height + 12) / viewport.scale),
                                      text: source, fontSize: max(14, min(32, line.bounds.height * 0.85)) / viewport.scale,
                                      colorHex: "527B2B", backgroundHex: "FFFFFF", automatic: true,
                                      sourceInkBounds: inkBounds, recognizedUsing: line.method, recognitionConfidence: line.confidence)
                    cards.append(card)
                }
                store.editSection(recordUndo: false) { s in
                    let replacementBounds = cards.compactMap { $0.sourceInkBounds?.cgRect }
                    s.cards.removeAll { old in
                        old.automatic && old.recognizedUsing != "User correction"
                            && old.sourceInkBounds.map { source in replacementBounds.contains { $0.intersects(source.cgRect) } } == true
                    }
                    s.cards.append(contentsOf: cards)
                    s.recognizedText = lines.map(\.text).joined(separator: "\n")
                    s.recognizedAt = Date()
                }
                if manual {
                    store.notice = lines.isEmpty ? NNL("No handwriting was recognized in this view.") : NNL("Recognized text") + "\n\n" + lines.map(\.text).joined(separator: "\n")
                }
            } catch is CancellationError { }
            catch {
                if manual {
                    if let error = error as? NNRecognitionError { store.error = NNL(error.messageKey) }
                    else { store.fail(error) }
                }
            }
        }
    }
    private func exportPDF(whole: Bool) {
        canvasController.flush()
        guard let section = store.section else { return }
        do { shareURL = NNShareItem(url: try NNExporter.PDF(section: section, cache: store.assetCache, locale: locale,
                                                        viewport: whole ? nil : section.ink.viewport, viewportSize: canvasSize)) }
        catch { store.fail(error, prefix: "Export failed.") }
    }
    private func insertImage(_ url: URL) {
        guard let s = store.section else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let bytes = info.fileSize, bytes <= 100 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue * height.doubleValue <= 100_000_000,
                  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: 4096, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  let data = UIImage(cgImage: cgImage).pngData() else { throw NNStoreError.invalidDocument }
            let asset = try store.addAsset(data, extension: "png")
            let w = 360 / s.ink.viewport.scale, h = w * Double(cgImage.height) / Double(cgImage.width)
            let card = NNCard(kind: .image, rect: NNRect(x: s.ink.viewport.x - w / 2, y: s.ink.viewport.y - h / 2, width: w, height: h), asset: asset)
            store.editSection { $0.cards.append(card) }; selectedCard = card.id; store.preferences.tool = .navigate
        } catch { store.fail(error, prefix: "Image could not be imported.") }
    }
}

private enum NNEditorSidePanel { case pages, transcript }

// MARK: - Overlay geometry (Foundation-only; executed in layout tests)

struct NNEditorOverlayFrames {
    var controls: CGRect?
    var controlsVertical = false
    var escapeOnly = false
    var navigation: CGRect?
    var audio: CGRect?
    var status: CGRect?
    var dock: CGRect?
    var dockVertical = false
    var dockExpanded = false
    var occupied: [CGRect] { [controls, navigation, audio, status, dock].compactMap { $0 } }

    static func make(safe: CGRect, reserved: [CGRect], immersive: Bool, readOnly: Bool,
                     expandedDock: Bool, horizontalDock: Bool, leadingDock: Bool,
                     hasAudio: Bool) -> NNEditorOverlayFrames {
        var result = NNEditorOverlayFrames()
        var obstacles = reserved
        func take(_ size: CGSize, toward point: CGPoint) -> CGRect? {
            let frame = NNOverlayGeometry.place(size, in: safe, avoiding: obstacles, toward: point)
            if let frame { obstacles.append(frame) }
            return frame
        }
        let topLeading = CGPoint(x: safe.minX, y: safe.minY)
        if immersive {
            result.controls = take(CGSize(width: 140, height: 52), toward: topLeading)
            if result.controls == nil {
                result.controls = take(CGSize(width: 52, height: 140), toward: topLeading)
                result.controlsVertical = true
            }
            if result.controls == nil {
                result.controls = take(CGSize(width: 52, height: 52), toward: topLeading)
                result.escapeOnly = true
            }
        }
        let bottomLeading = CGPoint(x: safe.minX, y: safe.maxY)
        result.navigation = take(CGSize(width: 136, height: 52), toward: bottomLeading)
            ?? take(CGSize(width: 52, height: 52), toward: bottomLeading)
        let bottomTrailing = CGPoint(x: safe.maxX, y: safe.maxY)
        if hasAudio { result.audio = take(CGSize(width: 108, height: 52), toward: bottomTrailing) }
        else if !immersive { result.status = take(CGSize(width: 96, height: 32), toward: bottomTrailing) }
        if !readOnly, let dock = NNOverlayGeometry.dock(in: safe, avoiding: obstacles,
                                                      horizontal: horizontalDock, leading: leadingDock,
                                                      expanded: expandedDock) {
            result.dock = dock.frame
            result.dockVertical = dock.vertical
            result.dockExpanded = dock.expanded
        }
        return result
    }
}

enum NNOverlayGeometry {
    /// Split free rectangles around real obstacles. The canvas itself keeps its
    /// full bounds; only interactive controls use these placement rectangles.
    static func freeRectangles(in bounds: CGRect, avoiding obstacles: [CGRect]) -> [CGRect] {
        guard valid(bounds) else { return [] }
        var available = [bounds]
        for obstacle in obstacles where valid(obstacle) {
            let exclusion = obstacle.insetBy(dx: -4, dy: -4)
            var remaining: [CGRect] = []
            for area in available {
                let cut = area.intersection(exclusion)
                if cut.isNull || cut.isEmpty { remaining.append(area); continue }
                // Disjoint pieces keep scoring deterministic and avoid double
                // counting space around camera cutouts and fold divisions.
                remaining += [
                    CGRect(x: area.minX, y: area.minY, width: area.width, height: cut.minY - area.minY),
                    CGRect(x: area.minX, y: cut.maxY, width: area.width, height: area.maxY - cut.maxY),
                    CGRect(x: area.minX, y: cut.minY, width: cut.minX - area.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: area.maxX - cut.maxX, height: cut.height)
                ].filter { $0.width > 0 && $0.height > 0 }
            }
            available = remaining
        }
        return available
    }

    static func place(_ size: CGSize, in bounds: CGRect, avoiding obstacles: [CGRect], toward target: CGPoint) -> CGRect? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              target.x.isFinite, target.y.isFinite else { return nil }
        return freeRectangles(in: bounds, avoiding: obstacles).compactMap { area -> CGRect? in
            guard area.width >= size.width, area.height >= size.height else { return nil }
            return CGRect(x: min(area.maxX - size.width, max(area.minX, target.x - size.width / 2)),
                          y: min(area.maxY - size.height, max(area.minY, target.y - size.height / 2)),
                          width: size.width, height: size.height)
        }.min { first, second in
            hypot(first.midX - target.x, first.midY - target.y) < hypot(second.midX - target.x, second.midY - target.y)
        }
    }

    static func dock(in bounds: CGRect, avoiding obstacles: [CGRect], horizontal: Bool,
                     leading: Bool, expanded: Bool) -> (frame: CGRect, vertical: Bool, expanded: Bool)? {
        if expanded {
            let free = freeRectangles(in: bounds, avoiding: obstacles)
            for useHorizontal in [horizontal, !horizontal] {
                let target = CGPoint(x: useHorizontal ? bounds.midX : leading ? bounds.minX : bounds.maxX,
                                     y: useHorizontal ? bounds.minY : bounds.midY)
                let candidates = free.compactMap { area -> CGRect? in
                    let size = useHorizontal
                        ? CGSize(width: min(760, area.width), height: 52)
                        : CGSize(width: 52, height: min(710, area.height))
                    guard area.width >= size.width, area.height >= size.height,
                          (useHorizontal ? size.width : size.height) >= 196 else { return nil }
                    return CGRect(x: min(area.maxX - size.width, max(area.minX, target.x - size.width / 2)),
                                  y: min(area.maxY - size.height, max(area.minY, target.y - size.height / 2)),
                                  width: size.width, height: size.height)
                }
                if let best = candidates.min(by: { first, second in
                    func score(_ frame: CGRect) -> CGFloat {
                        let edgeError = useHorizontal ? abs(frame.minY - bounds.minY)
                            : leading ? abs(frame.minX - bounds.minX) : abs(frame.maxX - bounds.maxX)
                        let crossError = useHorizontal ? abs(frame.midX - target.x) : abs(frame.midY - target.y)
                        return edgeError * 4 + crossError - (useHorizontal ? frame.width : frame.height) * 0.05
                    }
                    return score(first) < score(second)
                }) { return (best, !useHorizontal, true) }
            }
        }
        let target = CGPoint(x: leading ? bounds.minX : bounds.maxX, y: bounds.minY)
        guard let frame = place(CGSize(width: 52, height: 52), in: bounds, avoiding: obstacles, toward: target) else { return nil }
        return (frame, !horizontal, false)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.width > 0 && rect.height > 0 &&
            rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite
    }
}

@MainActor private enum NNReservedLayout {
    static func regions(in proxy: GeometryProxy) -> [CGRect] {
        #if NEO_DUO_SDK || compiler(>=6.4)
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division).map(\.frame)
                + proxy.reservedRegions(kind: .occlusion).map(\.frame)
        }
        #endif
        return []
    }
    static func safeRect(size: CGSize, insets: EdgeInsets) -> CGRect {
        let left = max(0, insets.leading) + 8, right = max(0, insets.trailing) + 8
        let top = max(0, insets.top) + 8, bottom = max(0, insets.bottom) + 8
        return CGRect(x: left, y: top, width: max(0, size.width - left - right),
                      height: max(0, size.height - top - bottom))
    }
}

enum NNImportTypes {
    static var documents: [UTType] { [.pdf, .plainText, .json] + [UTType(filenameExtension: "docx"), UTType(filenameExtension: "neonote")].compactMap { $0 } }
}
private enum NNColorName {
    static func key(_ hex: String) -> String {
        switch hex { case "25283D": return "Ink blue"; case "6658D3": return "Violet"; case "D74858": return "Red"; case "288B80": return "Teal"; default: return "Gold" }
    }
}
extension NNTool {
    var label: String {
        switch self {
        case .pen: return "Pen"
        case .pencil: return "Pencil"
        case .marker: return "Highlighter"
        case .monoline: return "Monoline"
        case .fountainPen: return "Fountain pen"
        case .watercolor: return "Watercolor"
        case .crayon: return "Crayon"
        case .eraser: return "Whole-stroke eraser"
        case .bitmapEraser: return "Partial eraser"
        case .lasso: return "Lasso"
        case .navigate: return "Hand"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .arrow: return "Arrow"
        }
    }
}
extension Color { init(nnHex: String) { self.init(uiColor: UIColor(nnHex: nnHex)) } }
private struct NNShareItem: Identifiable { let id = UUID(); let url: URL }
@MainActor private struct NNShareSheet: UIViewControllerRepresentable {
    let url: URL; let completion: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in Task { @MainActor in completion() } }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) { }
}

#endif
