// Nifla — Stone 5: the runtime that compiled programs carry.
//
// When niflac compiles a Nifla program, it translates the program
// into Swift and compiles it together with this file. Everything
// here mirrors the interpreter's values and rules — the same kinds,
// the same plain-words errors, the same guards — so a compiled
// program behaves exactly as the interpreter would have run it,
// line for line. The difference is only in how it runs: native
// code, no interpreter involved.
//
// Part of Nifla, a public-domain programming language by Tyler
// Kovalevich. See the Unlicense in the LICENSE file at the root of
// this repository.

import Foundation

// An error in plain words — the same shape the interpreter uses.
struct NiflaError: Error {
    let line: Int
    let message: String
    var spoken: String { "Line \(line): \(message)" }
}

// How a number is written out for people: whole numbers without a
// trailing ".0", decimals plainly.
func formatNumber(_ value: Double) -> String {
    if value == value.rounded() && abs(value) < 1e15 {
        return String(Int(value))
    }
    return String(value)
}

// An object: named fields, kept in the order they were first
// written. A class on purpose — objects are shared by reference,
// the way JavaScript's are.
final class NiflaObject {
    private(set) var fieldNames: [String] = []
    private var values: [String: Value] = [:]

    func value(for name: String) -> Value? {
        values[name]
    }

    func set(_ name: String, _ value: Value) {
        if values[name] == nil { fieldNames.append(name) }
        values[name] = value
    }

    // Takes a field out (Stone 10): hands back the value it held,
    // or nil when the object has no such field.
    func remove(_ name: String) -> Value? {
        guard let value = values[name] else { return nil }
        values[name] = nil
        fieldNames.removeAll { $0 == name }
        return value
    }
}

// A list (Stone 6): values in order, in a class on purpose —
// lists are shared by reference, the way objects are.
final class NiflaList {
    var items: [Value] = []

    init(items: [Value] = []) {
        self.items = items
    }
}

// A block of bytes (Stone 9): raw memory, a fixed number of
// bytes, each a whole number from 0 to 255. A class on purpose —
// shared by reference, so a floor block handed the block works
// on the very memory the high-level side reads back afterwards.
final class NiflaBytes {
    var data: [UInt8]

    init(count: Int) {
        data = [UInt8](repeating: 0, count: count)
    }
}

enum Value {
    case number(Double)
    case text(String)
    case boolean(Bool)
    case object(NiflaObject)
    case list(NiflaList)
    case bytes(NiflaBytes)
    // Stone 19: the empty value — what 'nothing' stands for,
    // and what a 'maybe' variable holds when it holds nothing.
    case nothing

    // Whether this value is the empty value.
    var isNothing: Bool {
        if case .nothing = self { return true }
        return false
    }

    // How the value is shown by `say`.
    var spoken: String {
        render(seen: [], quoted: false)
    }

    private func render(seen: Set<ObjectIdentifier>, quoted: Bool) -> String {
        switch self {
        case .number(let value): return formatNumber(value)
        case .text(let value): return quoted ? "\"\(value)\"" : value
        case .boolean(let value): return value ? "true" : "false"
        case .object(let object):
            let id = ObjectIdentifier(object)
            if seen.contains(id) { return "..." }
            if object.fieldNames.isEmpty { return "{ }" }
            var inner = seen
            inner.insert(id)
            let parts = object.fieldNames.map { name in
                "\(name): \(object.value(for: name)!.render(seen: inner, quoted: true))"
            }
            return "{ " + parts.joined(separator: ", ") + " }"
        case .list(let list):
            let id = ObjectIdentifier(list)
            if seen.contains(id) { return "..." }
            if list.items.isEmpty { return "[]" }
            var inner = seen
            inner.insert(id)
            let parts = list.items.map { $0.render(seen: inner, quoted: true) }
            return "[" + parts.joined(separator: ", ") + "]"
        case .bytes(let bytes):
            let parts = bytes.data.map { String($0) }
            return "bytes(" + parts.joined(separator: ", ") + ")"
        case .nothing:
            return "nothing"
        }
    }

    // How the value is described inside an error message.
    var described: String {
        switch self {
        case .number(let value): return "the number \(formatNumber(value))"
        case .text(let value): return "the text \"\(value)\""
        case .boolean(let value): return value ? "true" : "false"
        case .object(let object):
            if object.fieldNames.isEmpty { return "an object with no fields yet" }
            return "an object with the fields \(object.fieldNames.joined(separator: ", "))"
        case .list(let list):
            switch list.items.count {
            case 0: return "an empty list"
            case 1: return "a list of 1 item"
            default: return "a list of \(list.items.count) items"
            }
        case .bytes(let bytes):
            switch bytes.data.count {
            case 0: return "an empty block of bytes"
            case 1: return "a block of 1 byte"
            default: return "a block of \(bytes.data.count) bytes"
            }
        case .nothing:
            return "nothing"
        }
    }
}

// One scope of variables, linked to the scope around it — the same
// shape the interpreter uses.
final class Scope {
    private var values: [String: Value] = [:]
    // Stone 18: the kind annotation a variable in this scope was
    // made with, if any — the runtime guard's memory of the
    // promise, consulted whenever the variable is set.
    private var annotations: [String: String] = [:]
    private let parent: Scope?

    init(parent: Scope? = nil) {
        self.parent = parent
    }

    func lookup(_ name: String) -> Value? {
        values[name] ?? parent?.lookup(name)
    }

    func declareAnnotation(_ name: String, _ kindWord: String) {
        annotations[name] = kindWord
    }

    func annotation(for name: String) -> String? {
        annotations[name] ?? parent?.annotation(for: name)
    }

    func isDeclaredHere(_ name: String) -> Bool {
        values[name] != nil
    }

    func declare(_ name: String, _ value: Value) {
        values[name] = value
    }

    func assign(_ name: String, _ value: Value) -> Bool {
        if values[name] != nil {
            values[name] = value
            return true
        }
        return parent?.assign(name, value) ?? false
    }

    func allNames() -> [String] {
        var names = Array(values.keys)
        if let parent { names += parent.allNames() }
        return names
    }
}

// Edit distance between two words, for spelling suggestions.
func editDistance(_ a: String, _ b: String) -> Int {
    let aChars = Array(a)
    let bChars = Array(b)
    if aChars.isEmpty { return bChars.count }
    if bChars.isEmpty { return aChars.count }
    var previous = Array(0...bChars.count)
    var current = [Int](repeating: 0, count: bChars.count + 1)
    for i in 1...aChars.count {
        current[0] = i
        for j in 1...bChars.count {
            let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
        }
        swap(&previous, &current)
    }
    return previous[bChars.count]
}

// How a 'give' line hands its value back: thrown, and caught by the
// call that is running the function.
struct NiflaReturn: Error {
    let value: Value
    let line: Int
}

// Stone 18: the kind word a value answers to — the annotation
// vocabulary — used by the runtime guards, as in the interpreter.
func valueKindWord(_ value: Value) -> String {
    switch value {
    case .number: return "number"
    case .text: return "text"
    case .boolean: return "boolean"
    case .object: return "object"
    case .list: return "list"
    case .bytes: return "bytes"
    case .nothing: return "nothing"
    }
}

// How a kind word is spoken of in a guard's message.
func kindPhrase(_ kindWord: String) -> String {
    // Stone 19: a 'maybe' mark is spoken as the kind it names,
    // or nothing.
    if kindWord.hasPrefix("maybe ") {
        return kindPhrase(String(kindWord.dropFirst("maybe ".count))) + " or nothing"
    }
    switch kindWord {
    case "number": return "a number"
    case "text": return "some text"
    case "boolean": return "a true/false value"
    case "list": return "a list"
    case "object": return "an object"
    case "bytes": return "a block of bytes"
    case "nothing": return "nothing"
    default: return kindWord
    }
}

// Whether a value (or the lack of one, from a function that
// gave nothing back) satisfies an annotation.
func kindSatisfies(_ kindWord: String, _ value: Value?) -> Bool {
    // Stone 19: 'nothing' is a value now — the empty value
    // satisfies a 'nothing' mark, and so does a function that
    // gave nothing back at all.
    if kindWord == "nothing" {
        guard let value else { return true }
        return value.isNothing
    }
    // Stone 19: a 'maybe' mark is satisfied by the kind it
    // names, by the empty value, and by a function that gave
    // nothing back.
    if kindWord.hasPrefix("maybe ") {
        guard let value else { return true }
        if value.isNothing { return true }
        return valueKindWord(value) == String(kindWord.dropFirst("maybe ".count))
    }
    guard let value else { return false }
    return valueKindWord(value) == kindWord
}

// Stone 19: the words that follow an operation's refusal when
// one side was the empty value — the same text the interpreter
// speaks (see nothingNote there).
let nothingNote = " Nothing is the empty value: there is nothing there to work with. If a value might be nothing, check it first — if value == nothing { ... } else { ... } — and use it in the 'else', where it is known to be there."

// A built-in tool (Stone 6): a function every Nifla program has
// from the start, without making it. `params` names the values it
// takes, for plain-words messages; `example` shows a call to it.
// This table is the runtime's own copy of the interpreter's, and
// the two must agree.
struct BuiltinDef {
    let params: [String]
    let example: String
}

let builtinTools: [String: BuiltinDef] = [
    "length": BuiltinDef(params: ["value"], example: "length(\"Tyler\")"),
    "join": BuiltinDef(params: ["list", "separator"], example: "join(words, \" \")"),
    "split": BuiltinDef(params: ["text", "separator"], example: "split(\"a,b\", \",\")"),
    "part": BuiltinDef(params: ["text", "start", "count"], example: "part(\"Tyler\", 0, 2)"),
    "find": BuiltinDef(params: ["text", "piece"], example: "find(\"Tyler\", \"y\")"),
    "append": BuiltinDef(params: ["list", "value"], example: "append(items, 4)"),
    "readfile": BuiltinDef(params: ["path"], example: "readfile(\"notes.txt\")"),
    "readbytes": BuiltinDef(params: ["path"], example: "readbytes(\"notes.txt\")"),
    "writefile": BuiltinDef(params: ["path", "text"], example: "writefile(\"notes.txt\", \"Shalom\")"),
    "arguments": BuiltinDef(params: [], example: "arguments()"),
    "runprogram": BuiltinDef(params: ["program", "words"], example: "runprogram(\"echo\", [\"Shalom\"])"),
    "makebytes": BuiltinDef(params: ["count"], example: "makebytes(8)"),
    "sayerr": BuiltinDef(params: ["value"], example: "sayerr(\"Mind the step.\")"),
    "exitwith": BuiltinDef(params: ["code"], example: "exitwith(1)"),
    "removeat": BuiltinDef(params: ["list", "index"], example: "removeat(items, 0)"),
    "insertat": BuiltinDef(params: ["list", "index", "value"], example: "insertat(items, 0, 4)"),
    "sorted": BuiltinDef(params: ["list"], example: "sorted(items)"),
    "fieldnames": BuiltinDef(params: ["object"], example: "fieldnames(person)"),
    "removefield": BuiltinDef(params: ["object", "name"], example: "removefield(person, \"town\")"),
    "asnumber": BuiltinDef(params: ["text"], example: "asnumber(\"620\")"),
    "bitand": BuiltinDef(params: ["first", "second"], example: "bitand(12, 10)"),
    "bitor": BuiltinDef(params: ["first", "second"], example: "bitor(12, 10)"),
    "bitxor": BuiltinDef(params: ["first", "second"], example: "bitxor(12, 10)"),
    "astext": BuiltinDef(params: ["bytes"], example: "astext(block)"),
    "codepoint": BuiltinDef(params: ["character"], example: "codepoint(\"α\")"),
    "ascharacter": BuiltinDef(params: ["point"], example: "ascharacter(945)"),
    "codepoints": BuiltinDef(params: ["text"], example: "codepoints(\"α\")"),
    "wholediv": BuiltinDef(params: ["first", "second"], example: "wholediv(17, 5)"),
    "leftover": BuiltinDef(params: ["first", "second"], example: "leftover(17, 5)"),
    "rounddown": BuiltinDef(params: ["value"], example: "rounddown(3.5)"),
    "roundup": BuiltinDef(params: ["value"], example: "roundup(3.5)"),
    "absolute": BuiltinDef(params: ["value"], example: "absolute(-7)"),
    "smallest": BuiltinDef(params: ["first", "second"], example: "smallest(3, 7)"),
    "largest": BuiltinDef(params: ["first", "second"], example: "largest(3, 7)"),
]

// The plain-words message for a call to a built-in tool with the
// wrong number of values.
func builtinCountMessage(name: String, def: BuiltinDef, given: Int) -> String {
    let takes: String
    switch def.params.count {
    case 0: takes = "no values"
    case 1: takes = "1 value (\(def.params[0]))"
    default: takes = "\(def.params.count) values (\(def.params.joined(separator: ", ")))"
    }
    return "The tool '\(name)' takes \(takes), but it was given \(given). Call it like: \(def.example)."
}

// Stone 26: reading a number out of text, the 'asnumber'
// tool's work. The accepted writing is plain: a '-' first
// when the number is below zero, then digits, then — if a
// fraction is wanted — one '.' and more digits. Nothing
// else: no spaces, no '+', no exponent letters. The value
// is built digit by digit in the language's own numbers,
// the same steps in every mirror, so every door reads the
// same text to the same number. Text that isn't written
// that way, and a number too big for the language's
// numbers to hold, come back as nil — the tool turns that
// into a problem 'attempt' can catch.
func readNumberText(_ text: String) -> Double? {
    // A character counts as a digit only when it is exactly
    // one of the ten plain digit characters — one scalar,
    // nothing riding on it.
    func digit(_ ch: Character) -> Double? {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first,
              scalar.value >= 48, scalar.value <= 57 else { return nil }
        return Double(scalar.value - 48)
    }
    let chars = Array(text)
    var i = 0
    var negative = false
    if i < chars.count && chars[i] == "-" {
        negative = true
        i += 1
    }
    var whole = 0.0
    var wholeDigits = 0
    while i < chars.count, let d = digit(chars[i]) {
        whole = whole * 10 + d
        wholeDigits += 1
        i += 1
    }
    guard wholeDigits > 0 else { return nil }
    var value = whole
    if i < chars.count && chars[i] == "." {
        i += 1
        var fraction = 0.0
        var scale = 1.0
        var fractionDigits = 0
        while i < chars.count, let d = digit(chars[i]) {
            fraction = fraction * 10 + d
            scale *= 10
            fractionDigits += 1
            i += 1
        }
        guard fractionDigits > 0 else { return nil }
        value = whole + fraction / scale
    }
    guard i == chars.count else { return nil }
    let signed = negative ? -value : value
    guard signed.isFinite else { return nil }
    return signed == 0 ? 0 : signed
}

// Stone 27: working with bits, the 'bitand', 'bitor', and
// 'bitxor' tools' shared work. A bit tool can only count
// the bits of a whole number from zero up, no bigger than
// the language's numbers hold exactly — 2^53, the reach
// the feather reckoning already trusts. Anything else is
// a problem 'attempt' can catch, said in plain words:
// a fraction has no bits to count, bits below zero have
// no plain counting, and past the exact reach the bits
// could not be counted honestly.
func bitToolNumber(_ value: Value, tool: String, line: Int) throws -> Double {
    guard case .number(let number) = value else {
        throw NiflaError(line: line, message: "'\(tool)' needs a whole number to work on, but it was given \(value.described).")
    }
    if number != number.rounded() {
        throw NiflaError(line: line, message: "'\(tool)' works on whole numbers — bits are counted in whole numbers — but it was given \(formatNumber(number)). Use a whole number, like \(formatNumber(number.rounded(.down))) or \(formatNumber(number.rounded(.up))).")
    }
    if number < 0 {
        throw NiflaError(line: line, message: "'\(tool)' works on whole numbers from zero up — bits below zero have no plain counting — but it was given \(formatNumber(number)).")
    }
    if number > 9007199254740992 {
        throw NiflaError(line: line, message: "'\(tool)' works on whole numbers up to 9007199254740992, as far as the language's numbers stay exact, but it was given a bigger one.")
    }
    return number
}

// The bits themselves, counted the same way in every
// mirror: place by place from the ones place up, each
// number halved as its bit is read — the very steps the
// self-made feather checker's 'xorbyte' walks by hand.
// 'keep' says whether a place stands in the answer,
// given the two numbers' bits at that place.
func combineBits(_ a: Double, _ b: Double, _ keep: (Bool, Bool) -> Bool) -> Double {
    var x = a
    var y = b
    var place = 1.0
    var out = 0.0
    while x > 0 || y > 0 {
        let xBit = x.truncatingRemainder(dividingBy: 2)
        let yBit = y.truncatingRemainder(dividingBy: 2)
        if keep(xBit == 1, yBit == 1) {
            out += place
        }
        x = (x - xBit) / 2
        y = (y - yBit) / 2
        place *= 2
    }
    return out
}

// Stone 30: dividing into whole numbers, the 'wholediv'
// tool's work. '/' gives the true quotient with its
// fraction; 'wholediv' gives the whole part alone, the
// fraction dropped toward zero — the way Swift's whole
// numbers divide, so wholediv(-7, 2) is -3. The numbers
// handed to it must themselves be whole, no bigger in
// size than the language's numbers hold exactly — 2^53,
// the reach the feather reckoning already trusts. A
// fraction, or a bigger one, is a problem 'attempt' can
// catch, said in plain words; dividing by zero is the
// same problem '/' raises, in the same words.
func wholeDivNumber(_ value: Value, tool: String, role: String, line: Int) throws -> Double {
    guard case .number(let number) = value else {
        throw NiflaError(line: line, message: "'\(tool)' needs \(role), but it was given \(value.described).")
    }
    if number != number.rounded() {
        throw NiflaError(line: line, message: "'\(tool)' works on whole numbers — it is the dividing that drops the fraction, not the numbers handed to it — but it was given \(formatNumber(number)). Use a whole number, like \(formatNumber(number.rounded(.down))) or \(formatNumber(number.rounded(.up))).")
    }
    if number > 9007199254740992 || number < -9007199254740992 {
        throw NiflaError(line: line, message: "'\(tool)' works on whole numbers up to 9007199254740992 in size, as far as the language's numbers stay exact, but it was given a bigger one.")
    }
    return number
}

// The quotient itself, counted the same way in every
// mirror: by doubling chunks of the divisor, the way a
// person divides on paper — take the biggest doubled
// chunk that still fits, take it away, and count how
// many it stood for — so every step is whole-number
// work the language's numbers hold exactly, and no
// mirror's own division can round the answer its own
// way. 'a' is the size of the number divided (zero or
// more) and 'b' the size of the number it is divided
// by (one or more); the sign is the caller's to restore.
func wholeQuotient(_ a: Double, _ b: Double) -> Double {
    var rest = a
    var quotient = 0.0
    while rest >= b {
        var chunk = b
        var count = 1.0
        while chunk + chunk <= rest {
            chunk += chunk
            count += count
        }
        rest -= chunk
        quotient += count
    }
    return quotient
}

// Stone 31: what a dividing leaves, the 'leftover'
// tool's work — the rest of the divided number after
// the divisor has been taken out of it 'wholediv'
// times. It is counted by the same doubling steps as
// the quotient: what remains when the last chunk is
// taken away. The sign is the divided number's, the
// way Swift's whole numbers leave it, so the two
// always add back up: wholediv(n, d) * d + leftover
// (n, d) is n. Until this stone the leftover was
// counted in the open, as n - wholediv(n, d) * d.
func wholeRest(_ a: Double, _ b: Double) -> Double {
    var rest = a
    while rest >= b {
        var chunk = b
        while chunk + chunk <= rest {
            chunk += chunk
        }
        rest -= chunk
    }
    return rest
}

// The place an item-setting line will write to: what a list
// slot and a bytes slot (Stone 9) have in common.
protocol ItemSlot {
    func set(_ value: Value) throws
}

// The place an item-setting line will write to: a list and the
// item's number in it, checked and ready.
struct ListSlot: ItemSlot {
    let list: NiflaList
    let index: Int

    func set(_ value: Value) throws {
        list.items[index] = value
    }
}

// The place a byte-setting line will write to (Stone 9): a block
// of bytes and the byte's number in it, checked and ready. The
// value itself is checked when it is stored — a byte must be a
// whole number from 0 to 255.
struct BytesSlot: ItemSlot {
    let bytes: NiflaBytes
    let index: Int
    let line: Int

    func set(_ value: Value) throws {
        bytes.data[index] = try Machine.byteValue(value, line: line)
    }
}

// A function made with 'make': the names it takes, the scope it was
// made in (its home), and its body as compiled Swift code.
struct FunctionDef {
    let params: [String]
    // Stone 18: the annotations on the 'make' line — a kind word
    // per parameter (nil where there is none) and the promised
    // kind after the arrow, if any.
    let paramKinds: [String?]
    let returnKind: String?
    let home: Scope
    let body: (Machine, Scope) throws -> Void
}

// The machine a compiled program runs on: the functions made so
// far, and the two kindness guards (loop passes, call depth), with
// the interpreter's own plain words for every problem.
final class Machine {
    // The runaway guard, re-counted by Stone 33 the way the
    // interpreter counts it: a million passes for ONE loop's run,
    // each loop starting with a fresh count of its own, kept on
    // this stack — never one count shared by the whole run.
    private var loopBudgets: [Int] = []
    private let loopPassLimit = 1_000_000

    private var functions: [String: FunctionDef] = [:]

    private var callDepth = 0
    private let callDepthLimit = 500

    // The words handed to this program when it was started, after
    // the program's own name — what arguments() gives (Stone 6).
    let programArguments: [String] = Array(CommandLine.arguments.dropFirst())

    // What 'say' does in a compiled program: the value's spoken
    // form and a new line, written straight to standard output —
    // not buffered — so that in a program with floor blocks
    // (Stone 7), whose raw writes are never buffered, everything
    // the program says comes out in the order it was said.
    func say(_ value: Value) {
        FileHandle.standardOutput.write(Data((value.spoken + "\n").utf8))
    }

    func tickLoop(line: Int) throws {
        if loopBudgets.isEmpty { loopBudgets.append(0) }
        loopBudgets[loopBudgets.count - 1] += 1
        if loopBudgets[loopBudgets.count - 1] > loopPassLimit {
            throw NiflaError(line: line, message: "This loop ran more than a million times and was stopped — it may never end. Check the condition, and make sure something inside the loop changes each time around, so it can finish.")
        }
    }

    // Runs one loop's whole run under a fresh pass budget of its
    // own (Stone 33): the translated loop sits inside this call,
    // and the budget is lifted however the loop ends — finished,
    // stopped by a problem, or left by a 'give' travelling out.
    func loopBudget(_ body: () throws -> Void) throws {
        loopBudgets.append(0)
        defer { loopBudgets.removeLast() }
        try body()
    }

    // --- variables -------------------------------------------------

    // The first half of a 'let' line: the interpreter checks for a
    // name already made in this block before it works the value out,
    // so the compiled program does the same, in the same order.
    func checkDeclare(_ name: String, in scope: Scope, line: Int) throws {
        if scope.isDeclaredHere(name) {
            throw NiflaError(line: line, message: "There is already a variable called '\(name)' in this block. To change what it holds, write: \(name) = ...")
        }
    }

    func lookup(_ name: String, in scope: Scope, line: Int) throws -> Value {
        if let value = scope.lookup(name) {
            return value
        }
        var message = "I don't know a variable called '\(name)' yet. You can make one with: let \(name) = ..."
        if let suggestion = closestName(to: name, in: scope) {
            message += " Did you mean '\(suggestion)'?"
        }
        throw NiflaError(line: line, message: message)
    }

    func assign(_ name: String, _ value: Value, in scope: Scope, line: Int) throws {
        // Stone 18: a variable with an annotation guards every
        // setting of it, in the interpreter's own words.
        if let kindWord = scope.annotation(for: name), !kindSatisfies(kindWord, value) {
            throw NiflaError(line: line, message: "'\(name)' is marked as \(kindPhrase(kindWord)) by its annotation, but this value is \(value.described). Change the value, or change the annotation.")
        }
        if !scope.assign(name, value) {
            throw NiflaError(line: line, message: "I can't set '\(name)', because no variable called '\(name)' has been made yet. Make one first with: let \(name) = ...")
        }
    }

    // Stone 18: the guard at an annotated 'let' line — the
    // value must be of the marked kind before the variable
    // exists.
    func checkAnnotation(name: String, kindWord: String, value: Value, line: Int) throws {
        if !kindSatisfies(kindWord, value) {
            throw NiflaError(line: line, message: "'\(name)' is marked as \(kindPhrase(kindWord)) by its annotation, but this value is \(value.described). Change the value, or change the annotation.")
        }
    }

    // --- objects ---------------------------------------------------

    func makeObject(_ fields: [(String, Value)]) -> Value {
        let object = NiflaObject()
        for (name, value) in fields {
            object.set(name, value)
        }
        return .object(object)
    }

    func readField(_ base: Value, _ name: String, line: Int) throws -> Value {
        guard case .object(let object) = base else {
            throw NiflaError(line: line, message: "I can't read the field '\(name)' of \(base.described), because only an object has fields. Make an object first, like: let person = { name: \"Tyler\" } — then person.name works.")
        }
        guard let value = object.value(for: name) else {
            throw missingFieldError(object: object, field: name, line: line)
        }
        return value
    }

    // For a field-setting line: the object whose field is being set,
    // checked before the new value is worked out, as the
    // interpreter does.
    func fieldTarget(_ base: Value, _ name: String, line: Int) throws -> NiflaObject {
        guard case .object(let object) = base else {
            throw NiflaError(line: line, message: "I can't set the field '\(name)' on \(base.described), because only an object has fields. Make an object first, like: let person = { name: \"Tyler\" } — then person.\(name) = ... works.")
        }
        return object
    }

    // --- lists (Stone 6) -------------------------------------------

    func makeList(_ items: [Value]) -> Value {
        .list(NiflaList(items: items))
    }

    // Checks that a value can pick an item: a whole number.
    func itemNumber(_ value: Value, line: Int) throws -> Int {
        guard case .number(let number) = value else {
            throw NiflaError(line: line, message: "I can't use \(value.described) to pick an item. Items are picked by a whole number — 0 for the first one, 1 for the second, and so on.")
        }
        guard number == number.rounded() && abs(number) < 1e15 else {
            throw NiflaError(line: line, message: "An item number must be a whole number, but I was given \(formatNumber(number)). Use a whole number, like 0, 1, or 2.")
        }
        return Int(number)
    }

    // Reads one item of a list, or one character of some text.
    func readIndex(_ base: Value, _ indexValue: Value, line: Int) throws -> Value {
        switch base {
        case .list(let list):
            let index = try itemNumber(indexValue, line: line)
            if list.items.isEmpty {
                throw NiflaError(line: line, message: "This list has no items yet, so there is no item \(index) to take from it. Items can be added with append — like: append(items, ...).")
            }
            guard index >= 0 && index < list.items.count else {
                throw NiflaError(line: line, message: "This list has \(list.items.count) items, numbered 0 to \(list.items.count - 1), but I was asked for item \(index).")
            }
            return list.items[index]

        case .text(let text):
            let index = try itemNumber(indexValue, line: line)
            let chars = Array(text)
            if chars.isEmpty {
                throw NiflaError(line: line, message: "This text has no characters yet, so there is no character \(index) to take from it.")
            }
            guard index >= 0 && index < chars.count else {
                throw NiflaError(line: line, message: "This text has \(chars.count) characters, numbered 0 to \(chars.count - 1), but I was asked for character \(index).")
            }
            return .text(String(chars[index]))

        case .bytes(let bytes):
            let index = try itemNumber(indexValue, line: line)
            if bytes.data.isEmpty {
                throw NiflaError(line: line, message: "This block of bytes has no bytes yet, so there is no byte \(index) to take from it. Make a bigger block with makebytes — like: makebytes(8).")
            }
            guard index >= 0 && index < bytes.data.count else {
                throw NiflaError(line: line, message: "This block of bytes has \(bytes.data.count) bytes, numbered 0 to \(bytes.data.count - 1), but I was asked for byte \(index).")
            }
            return .number(Double(bytes.data[index]))

        default:
            throw NiflaError(line: line, message: "I can't take an item from \(base.described). Only a list or some text has items to take from — like [1, 2, 3], where [0] takes the first item, or \"abc\", where [0] takes the first character.")
        }
    }

    // For an item-setting line: the list and number the line will
    // write to, checked before the new value is worked out, as the
    // interpreter checks them.
    func indexTarget(_ base: Value, _ indexValue: Value, line: Int) throws -> ItemSlot {
        switch base {
        case .list(let list):
            let index = try itemNumber(indexValue, line: line)
            if list.items.isEmpty {
                throw NiflaError(line: line, message: "This list has no items yet, so there is no item \(index) to set. To add an item at the end, use append — like: append(items, ...).")
            }
            guard index >= 0 && index < list.items.count else {
                throw NiflaError(line: line, message: "This list has \(list.items.count) items, numbered 0 to \(list.items.count - 1), so there is no item \(index) to set. To add an item at the end, use append — like: append(items, ...).")
            }
            return ListSlot(list: list, index: index)
        case .bytes(let bytes):
            let index = try itemNumber(indexValue, line: line)
            if bytes.data.isEmpty {
                throw NiflaError(line: line, message: "This block of bytes has no bytes yet, so there is no byte \(index) to set. Make a bigger block with makebytes — like: makebytes(8).")
            }
            guard index >= 0 && index < bytes.data.count else {
                throw NiflaError(line: line, message: "This block of bytes has \(bytes.data.count) bytes, numbered 0 to \(bytes.data.count - 1), so there is no byte \(index) to set.")
            }
            return BytesSlot(bytes: bytes, index: index, line: line)
        case .text:
            throw NiflaError(line: line, message: "I can't change one character of some text — once text is made, it doesn't change. To change it, build the new text and set the variable to it instead.")
        default:
            throw NiflaError(line: line, message: "I can only set an item in a list, like: items[0] = 30 — but this is \(base.described), which has no items to set.")
        }
    }

    // The items a 'for' loop walks: a list's items as they stand
    // when the loop begins, a text's characters one by one, or a
    // block of bytes' bytes as numbers (Stone 9).
    func forItems(_ value: Value, line: Int) throws -> [Value] {
        switch value {
        case .list(let list):
            return list.items
        case .text(let text):
            return Array(text).map { Value.text(String($0)) }
        case .bytes(let bytes):
            return bytes.data.map { Value.number(Double($0)) }
        default:
            throw NiflaError(line: line, message: "'for' needs a list, some text, or a block of bytes to walk through, but here it was given \(value.described). Write it like: for item in items { ... }")
        }
    }

    private func missingFieldError(object: NiflaObject, field name: String, line: Int) -> NiflaError {
        if object.fieldNames.isEmpty {
            return NiflaError(line: line, message: "This object has no fields yet, so it has no field called '\(name)'. You can add one by setting it, like: person.\(name) = ...")
        }
        var message = "This object has no field called '\(name)'. Its fields are: \(object.fieldNames.joined(separator: ", "))."
        if let suggestion = closestFieldName(to: name, in: object) {
            message += " Did you mean '\(suggestion)'?"
        }
        return NiflaError(line: line, message: message)
    }

    // --- the Floor (Stones 7 and 9) --------------------------------

    // Checks that a value can be stored in a block of bytes: a
    // whole number from 0 to 255.
    static func byteValue(_ value: Value, line: Int) throws -> UInt8 {
        guard case .number(let number) = value, number == number.rounded(), number >= 0, number <= 255 else {
            throw NiflaError(line: line, message: "A byte is a whole number from 0 to 255, but I was given \(value.described).")
        }
        return UInt8(number)
    }

    // Runs one floor block (Stone 9's desk): the values the block
    // was handed are checked and laid out — the whole numbers in
    // an array the block reads through r10/r11, the one block of
    // bytes as the very memory the block works on through
    // rbx/r12, and a results area (room for eight numbers) the
    // block writes extra answers into through r13, saying how
    // many with r14. The generated code hands over a closure that
    // calls the block's own assembly with those pointers.
    //
    // What the block gives back: the number its instructions
    // leave in rax, as since Stone 7 — or, when it wrote extra
    // answers, a list: the rax number first, then the extras in
    // the order it wrote them.
    func runFloor(args: [Value], line: Int, call: (UnsafePointer<Int64>?, Int64, UnsafeMutablePointer<UInt8>?, Int64, UnsafeMutablePointer<Int64>, UnsafeMutablePointer<Int64>) -> Int64) throws -> Value {
        var inputs: [Int64] = []
        var memory: NiflaBytes? = nil
        for arg in args {
            switch arg {
            case .number(let number):
                guard number == number.rounded() && abs(number) < 1e15 else {
                    throw NiflaError(line: line, message: "A floor block can be handed only whole numbers, but it was handed \(arg.described).")
                }
                inputs.append(Int64(number))
            case .bytes(let bytes):
                if memory != nil {
                    throw NiflaError(line: line, message: "A floor block can be handed only one block of bytes, but it was handed two.")
                }
                memory = bytes
            default:
                throw NiflaError(line: line, message: "A floor block can be handed numbers and one block of bytes, but it was given \(arg.described).")
            }
        }
        var results = [Int64](repeating: 0, count: 8)
        var resultCount: Int64 = 0
        let inputCount = Int64(inputs.count)
        let memoryCount = Int64(memory?.data.count ?? 0)
        let headline: Int64 = results.withUnsafeMutableBufferPointer { resultsBuffer in
            withUnsafeMutablePointer(to: &resultCount) { countPointer in
                inputs.withUnsafeBufferPointer { inputsBuffer in
                    if let memory {
                        return memory.data.withUnsafeMutableBufferPointer { memoryBuffer in
                            call(inputsBuffer.baseAddress, inputCount,
                                 memoryBuffer.baseAddress, memoryCount,
                                 resultsBuffer.baseAddress!, countPointer)
                        }
                    }
                    return call(inputsBuffer.baseAddress, inputCount,
                                nil, 0,
                                resultsBuffer.baseAddress!, countPointer)
                }
            }
        }
        let extra = Int(max(0, min(8, resultCount)))
        if extra == 0 {
            return .number(Double(headline))
        }
        let list = NiflaList()
        list.items.append(.number(Double(headline)))
        for index in 0..<extra {
            list.items.append(.number(Double(results[index])))
        }
        return .list(list)
    }

    // --- operators -------------------------------------------------

    func negate(_ value: Value, line: Int) throws -> Value {
        guard case .number(let number) = value else {
            throw NiflaError(line: line, message: "I can only put a minus sign in front of a number, but here it was in front of \(value.described).")
        }
        return .number(-number)
    }

    func apply(_ op: String, _ left: Value, _ right: Value, line: Int) throws -> Value {
        switch op {
        case "+":
            if case .text = left {
                return .text(left.spoken + right.spoken)
            }
            if case .text = right {
                return .text(left.spoken + right.spoken)
            }
            if case .number(let a) = left, case .number(let b) = right {
                return .number(a + b)
            }
            if left.isNothing || right.isNothing {
                throw NiflaError(line: line, message: "I can't add \(left.described) and \(right.described). '+' adds two numbers, or joins text together.\(nothingNote)")
            }
            throw NiflaError(line: line, message: "I can't add \(left.described) and \(right.described). '+' adds two numbers, or joins text together.")

        case "-", "*", "/":
            guard case .number(let a) = left, case .number(let b) = right else {
                let verb = op == "-" ? "subtract" : (op == "*" ? "multiply" : "divide")
                if left.isNothing || right.isNothing {
                    throw NiflaError(line: line, message: "I can't \(verb) \(left.described) and \(right.described). '\(op)' works on two numbers. (Only '+' joins text.)\(nothingNote)")
                }
                throw NiflaError(line: line, message: "I can't \(verb) \(left.described) and \(right.described). '\(op)' works on two numbers. (Only '+' joins text.)")
            }
            switch op {
            case "-": return .number(a - b)
            case "*": return .number(a * b)
            default:
                if b == 0 {
                    throw NiflaError(line: line, message: "I can't divide by zero. Dividing needs a second number that isn't zero.")
                }
                return .number(a / b)
            }

        case "==", "!=":
            let equal: Bool
            switch (left, right) {
            case (.number(let a), .number(let b)): equal = a == b
            case (.text(let a), .text(let b)): equal = a == b
            case (.boolean(let a), .boolean(let b)): equal = a == b
            case (.object(let a), .object(let b)): equal = a === b
            case (.list(let a), .list(let b)): equal = a === b
            case (.bytes(let a), .bytes(let b)): equal = a === b
            case (.nothing, .nothing): equal = true
            default: equal = false
            }
            return .boolean(op == "==" ? equal : !equal)

        case "<", "<=", ">", ">=":
            guard case .number(let a) = left, case .number(let b) = right else {
                if left.isNothing || right.isNothing {
                    throw NiflaError(line: line, message: "I can't compare \(left.described) and \(right.described) with '\(op)'. '\(op)' compares two numbers. (Text and true/false values can be checked with == and !=.)\(nothingNote)")
                }
                throw NiflaError(line: line, message: "I can't compare \(left.described) and \(right.described) with '\(op)'. '\(op)' compares two numbers. (Text and true/false values can be checked with == and !=.)")
            }
            switch op {
            case "<": return .boolean(a < b)
            case "<=": return .boolean(a <= b)
            case ">": return .boolean(a > b)
            default: return .boolean(a >= b)
            }

        default:
            throw NiflaError(line: line, message: "I don't know the sign '\(op)'.")
        }
    }

    // --- decisions and loops ----------------------------------------

    // The deciding value of an 'if' or 'while', checked the way the
    // interpreter checks it.
    func decide(_ value: Value, kind: String, line: Int) throws -> Bool {
        guard case .boolean(let flag) = value else {
            if kind == "if" {
                throw NiflaError(line: line, message: "'if' needs a true or false value to decide with, but here it was given \(value.described). Try a comparison, like: if years > 12 { ... }")
            }
            throw NiflaError(line: line, message: "'while' needs a true or false value to decide with, but here it was given \(value.described). Try a comparison, like: while years < 40 { ... }")
        }
        return flag
    }

    // A 'repeat' count, worked out and checked the way the
    // interpreter checks it.
    func repeatCount(_ value: Value, line: Int) throws -> Double {
        guard case .number(let count) = value else {
            throw NiflaError(line: line, message: "'repeat' needs a number saying how many times to run, but here it was given \(value.described). Write it like: repeat 3 { ... }")
        }
        if count < 0 {
            throw NiflaError(line: line, message: "'repeat' was told to run \(formatNumber(count)) times, but a count can't be negative — a loop can't run less than zero times. Use zero or more, like: repeat 3 { ... }")
        }
        if count != count.rounded() {
            throw NiflaError(line: line, message: "'repeat' was told to run \(formatNumber(count)) times, but a loop can only run a whole number of times. Use a whole number instead, like \(formatNumber(count.rounded(.down))) or \(formatNumber(count.rounded(.up))).")
        }
        return count
    }

    // --- functions ---------------------------------------------------

    func define(_ name: String, params: [String], paramKinds: [String?], returnKind: String?, home: Scope, line: Int, body: @escaping (Machine, Scope) throws -> Void) throws {
        if builtinTools[name] != nil {
            throw NiflaError(line: line, message: "There is already a built-in tool called '\(name)' — every Nifla program has it from the start. A function can't be made with that name; rename the function.")
        }
        if functions[name] != nil {
            throw NiflaError(line: line, message: "There is already a function called '\(name)'. Each function needs its own name — rename this one, or take out the earlier 'make \(name)'.")
        }
        functions[name] = FunctionDef(params: params, paramKinds: paramKinds, returnKind: returnKind, home: home, body: body)
    }

    // A 'give' line outside any function.
    func giveOutside(line: Int) throws -> Never {
        throw NiflaError(line: line, message: "'give' hands a value back from a function to whoever called it, but this line is not inside a function. To show a value here, use 'say' instead.")
    }

    // A call used inside an expression: it must give a value back.
    func callValue(_ name: String, args: [() throws -> Value], line: Int) throws -> Value {
        guard let value = try callFunction(name: name, argExprs: args, line: line) else {
            throw NiflaError(line: line, message: "The function '\(name)' finished without giving a value back, so there is nothing to use here. Add a 'give' line inside '\(name)', or call it on its own line instead.")
        }
        return value
    }

    // A call on its own line: run for what it does; any value it
    // gives back is simply not used.
    func callStatement(_ name: String, args: [() throws -> Value], line: Int) throws {
        _ = try callFunction(name: name, argExprs: args, line: line)
    }

    // Runs one call, in the interpreter's own order: a built-in
    // tool first (every program has them); for a made function, the
    // function must exist, then the handed values are worked out,
    // then their number is checked, then the depth guard, then the
    // body runs in a fresh scope inside the function's home.
    private func callFunction(name: String, argExprs: [() throws -> Value], line: Int) throws -> Value? {
        if let builtin = builtinTools[name] {
            let args = try argExprs.map { try $0() }
            guard args.count == builtin.params.count else {
                throw NiflaError(line: line, message: builtinCountMessage(name: name, def: builtin, given: args.count))
            }
            return try runBuiltin(name, args: args, line: line)
        }
        guard let def = functions[name] else {
            var message = "I don't know a function called '\(name)' yet. You can make one with: make \(name)(...) { ... }"
            if let suggestion = closestFunctionName(to: name) {
                message += " Did you mean '\(suggestion)'?"
            }
            throw NiflaError(line: line, message: message)
        }
        let args = try argExprs.map { try $0() }
        guard args.count == def.params.count else {
            throw NiflaError(line: line, message: "The function '\(name)' takes \(takesText(def.params)), but it was given \(args.count). Make the call match how the function was made: \(name)(\(def.params.joined(separator: ", "))).")
        }
        // Stone 18: the guards at the annotated boundaries of
        // the call — each annotated parameter checks the value
        // handed to it, here at the call.
        for (index, param) in def.params.enumerated() {
            if index < def.paramKinds.count, let kindWord = def.paramKinds[index], !kindSatisfies(kindWord, args[index]) {
                throw NiflaError(line: line, message: "The value handed to '\(name)' for '\(param)' is \(args[index].described), but '\(param)' is marked as \(kindPhrase(kindWord)) by its annotation. Change what the call hands over, or change the annotation.")
            }
        }
        guard callDepth < callDepthLimit else {
            throw NiflaError(line: line, message: "This call is more than five hundred functions deep and was stopped — it may never finish. A function that calls itself needs a way to stop, like an 'if' that gives an answer for the smallest case instead of calling again.")
        }
        callDepth += 1
        defer { callDepth -= 1 }
        let callScope = Scope(parent: def.home)
        for (index, param) in def.params.enumerated() {
            callScope.declare(param, args[index])
            if index < def.paramKinds.count, let kindWord = def.paramKinds[index] {
                callScope.declareAnnotation(param, kindWord)
            }
        }
        do {
            try def.body(self, callScope)
        } catch let signal as NiflaReturn {
            if let returnKind = def.returnKind, !kindSatisfies(returnKind, signal.value) {
                throw NiflaError(line: signal.line, message: "'\(name)' is marked to give back \(kindPhrase(returnKind)) by its annotation, but this 'give' hands back \(signal.value.described). Change the value, or change the annotation.")
            }
            // Stone 19: a function marked '-> nothing' never
            // hands a value back — a 'give nothing' line inside
            // it is an early way out, and the empty value it
            // names is absorbed by the promise.
            if def.returnKind == "nothing" {
                return nil
            }
            return signal.value
        }
        if let returnKind = def.returnKind {
            // Stone 19: a function marked 'maybe' that finishes
            // without a 'give' hands back the empty value.
            if returnKind.hasPrefix("maybe ") {
                return .nothing
            }
            if returnKind != "nothing" {
                throw NiflaError(line: line, message: "'\(name)' is marked to give back \(kindPhrase(returnKind)) by its annotation, but it finished without giving a value back. Add a 'give' line inside '\(name)', or change the annotation.")
            }
        }
        return nil
    }

    private func takesText(_ params: [String]) -> String {
        switch params.count {
        case 0: return "no values"
        case 1: return "1 value (\(params[0]))"
        default: return "\(params.count) values (\(params.joined(separator: ", ")))"
        }
    }

    private func closestFunctionName(to name: String) -> String? {
        var best: (name: String, distance: Int)? = nil
        for candidate in Array(functions.keys) + Array(builtinTools.keys) where candidate != name {
            let distance = editDistance(name, candidate)
            if distance <= 2 && (best == nil || distance < best!.distance) {
                best = (candidate, distance)
            }
        }
        return best?.name
    }

    // Runs a built-in tool (Stone 6) on values already worked out —
    // the runtime's mirror of the interpreter's own tool-running,
    // with the same plain words.
    private func runBuiltin(_ name: String, args: [Value], line: Int) throws -> Value {
        switch name {
        case "length":
            switch args[0] {
            case .text(let text): return .number(Double(text.count))
            case .list(let list): return .number(Double(list.items.count))
            case .object(let object): return .number(Double(object.fieldNames.count))
            case .bytes(let bytes): return .number(Double(bytes.data.count))
            default:
                throw NiflaError(line: line, message: "'length' measures some text, a list, an object, or a block of bytes, but it was given \(args[0].described).")
            }

        case "makebytes":
            let count = try wholeCount(args[0], what: "The number of bytes to make", line: line)
            if count < 0 {
                throw NiflaError(line: line, message: "'makebytes' was told to make \(count) bytes, but a count can't be less than 0.")
            }
            if count > 16_777_216 {
                throw NiflaError(line: line, message: "'makebytes' was told to make \(count) bytes, but one block can hold at most 16777216 bytes.")
            }
            return .bytes(NiflaBytes(count: count))

        case "join":
            guard case .list(let list) = args[0] else {
                throw NiflaError(line: line, message: "'join' joins the items of a list into one piece of text, but it was given \(args[0].described) to join. Give it a list first, like: join(words, \" \").")
            }
            guard case .text(let separator) = args[1] else {
                throw NiflaError(line: line, message: "'join' needs some text to join the items with, like \" \" or \", \", but it was given \(args[1].described).")
            }
            return .text(list.items.map { $0.spoken }.joined(separator: separator))

        case "split":
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'split' splits some text into a list of pieces, but it was given \(args[0].described) to split.")
            }
            guard case .text(let separator) = args[1] else {
                throw NiflaError(line: line, message: "'split' needs some text to split by, like \",\", but it was given \(args[1].described).")
            }
            guard !separator.isEmpty else {
                throw NiflaError(line: line, message: "'split' can't split by an empty piece of text — there would be nothing to split on. Give it the text to split by, like: split(\"a,b\", \",\").")
            }
            let pieces = text.components(separatedBy: separator)
            return .list(NiflaList(items: pieces.map { Value.text($0) }))

        case "part":
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'part' takes a part of some text, but it was given \(args[0].described).")
            }
            guard case .number = args[1] else {
                throw NiflaError(line: line, message: "'part' needs a number saying which character to start at — 0 is the first — but it was given \(args[1].described).")
            }
            guard case .number = args[2] else {
                throw NiflaError(line: line, message: "'part' needs a number saying how many characters to take, but it was given \(args[2].described).")
            }
            let start = try wholeCount(args[1], what: "The character to start at", line: line)
            let count = try wholeCount(args[2], what: "The number of characters to take", line: line)
            let chars = Array(text)
            if start < 0 {
                throw NiflaError(line: line, message: "'part' was told to start at character \(start), but the first character is number 0 — a start can't be less than 0.")
            }
            if count < 0 {
                throw NiflaError(line: line, message: "'part' was told to take \(count) characters, but a count can't be less than 0.")
            }
            if start > chars.count {
                if chars.isEmpty {
                    throw NiflaError(line: line, message: "'part' was told to start at character \(start), but the text has no characters yet.")
                }
                throw NiflaError(line: line, message: "'part' was told to start at character \(start), but the text has only \(chars.count) characters, numbered 0 to \(chars.count - 1).")
            }
            if start + count > chars.count {
                throw NiflaError(line: line, message: "'part' was told to take \(count) characters starting at character \(start), but the text has only \(chars.count) characters, numbered 0 to \(chars.count - 1) — that runs past the end.")
            }
            return .text(String(chars[start..<(start + count)]))

        case "find":
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'find' looks for a piece of text inside some text, but it was given \(args[0].described) to look in.")
            }
            guard case .text(let piece) = args[1] else {
                throw NiflaError(line: line, message: "'find' looks for a piece of text inside some text, but it was given \(args[1].described) to look for.")
            }
            let chars = Array(text)
            let wanted = Array(piece)
            if wanted.isEmpty { return .number(0) }
            guard wanted.count <= chars.count else { return .number(-1) }
            for start in 0...(chars.count - wanted.count) {
                if Array(chars[start..<(start + wanted.count)]) == wanted {
                    return .number(Double(start))
                }
            }
            return .number(-1)

        case "append":
            guard case .list(let list) = args[0] else {
                throw NiflaError(line: line, message: "'append' adds a value to the end of a list, but it was given \(args[0].described) to add to.")
            }
            list.items.append(args[1])
            return .list(list)

        case "readfile":
            guard case .text(let path) = args[0] else {
                throw NiflaError(line: line, message: "'readfile' needs the name of a file, as text, but it was given \(args[0].described).")
            }
            do {
                return .text(try String(contentsOfFile: path, encoding: .utf8))
            } catch {
                throw NiflaError(line: line, message: "I couldn't read the file '\(path)'. Check the name and the folder, and try again.")
            }

        case "readbytes":
            // Stone 25: a file read as the bytes it is, not
            // as text — the reader the feather checker is
            // written with, since a feather's program bytes
            // are not text and 'readfile' honestly refuses
            // them. The block holds the file's bytes whole,
            // under the same 16 MiB cap as 'makebytes'.
            guard case .text(let path) = args[0] else {
                throw NiflaError(line: line, message: "'readbytes' needs the name of a file, as text, but it was given \(args[0].described).")
            }
            let data: Data
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: path))
            } catch {
                throw NiflaError(line: line, message: "I couldn't read the file '\(path)'. Check the name and the folder, and try again.")
            }
            guard data.count <= 16_777_216 else {
                throw NiflaError(line: line, message: "'readbytes' read the file '\(path)', but it holds \(data.count) bytes, and one block can hold at most 16777216 bytes.")
            }
            let block = NiflaBytes(count: data.count)
            block.data = [UInt8](data)
            return .bytes(block)

        case "asnumber":
            // Stone 26: a number read out of text — the
            // toolbox's answer to the one honest gap the
            // Tutorial names. Text that isn't a number
            // written plainly is a problem, and 'attempt'
            // can catch it, like a file that isn't there.
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'asnumber' needs some text to read a number from, but it was given \(args[0].described).")
            }
            guard let value = readNumberText(text) else {
                throw NiflaError(line: line, message: "'\(text)' is not a number 'asnumber' can read. A number is written with digits, a '-' first when it is below zero, and at most one '.' with digits after it — like 620 or -3.5.")
            }
            return .number(value)

        case "bitand", "bitor", "bitxor":
            // Stone 27: the bit tools — a bit stands in
            // the answer when it stands in both numbers
            // (bitand), in either one (bitor), or in one
            // but not the other (bitxor). The work the
            // self-made feather checker does by hand in
            // its 'xorbyte', given single words at last.
            let first = try bitToolNumber(args[0], tool: name, line: line)
            let second = try bitToolNumber(args[1], tool: name, line: line)
            switch name {
            case "bitand":
                return .number(combineBits(first, second) { $0 && $1 })
            case "bitor":
                return .number(combineBits(first, second) { $0 || $1 })
            default:
                return .number(combineBits(first, second) { $0 != $1 })
            }

        case "astext":
            // Stone 28: the text of a block of bytes —
            // the road back from bytes to text. 'readfile'
            // reads a file as text and honestly refuses
            // bytes that are not text; 'readbytes' holds
            // any bytes whole, and until this stone no
            // word could speak them as text, so a tool
            // holding bytes (the feather checker over a
            // card) had to build its letters one by one
            // and drop whatever it could not build.
            // The bytes are read as UTF-8, the writing
            // text is kept in; a run of bytes that is not
            // a letter stands in the text as the
            // replacement mark, the way every reader
            // shows it — never dropped, never guessed at.
            guard case .bytes(let block) = args[0] else {
                throw NiflaError(line: line, message: "'astext' needs a block of bytes to read as text, but it was given \(args[0].described).")
            }
            return .text(String(decoding: block.data, as: UTF8.self))

        case "codepoint":
            // Stone 62: a character's code point — the
            // word whose absence the front's boundary
            // list records, asked for at last. The text
            // must hold exactly one character, counted
            // as 'length' counts, and that character
            // must stand on one code point; a character
            // written with more than one (a letter and
            // its accent standing on separate points) is
            // refused plainly rather than answered with
            // only the first of its points.
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'codepoint' needs one character to read the code point of, but it was given \(args[0].described).")
            }
            let chars = Array(text)
            guard chars.count == 1 else {
                if chars.isEmpty {
                    throw NiflaError(line: line, message: "'codepoint' needs one character to read the code point of, but the text is empty — there is no character in it.")
                }
                throw NiflaError(line: line, message: "'codepoint' reads the code point of one character, but it was given \(chars.count) characters. Give it one character, like codepoint(\"α\").")
            }
            let scalars = Array(chars[0].unicodeScalars)
            guard scalars.count == 1 else {
                throw NiflaError(line: line, message: "The character '\(text)' is written with \(scalars.count) code points, so 'codepoint' has no single code point to give for it.")
            }
            return .number(Double(scalars[0].value))

        case "ascharacter":
            // Stone 62: the way back — the character
            // standing at a code point. The number must
            // be whole, and it must name a point where a
            // character can stand: from 0 to 1114111,
            // with the surrogate stretch (55296 to
            // 57343) left out, for those numbers never
            // stand alone as characters.
            guard case .number(let number) = args[0] else {
                throw NiflaError(line: line, message: "'ascharacter' needs a number — a code point — to read a character from, but it was given \(args[0].described).")
            }
            if number != number.rounded() {
                throw NiflaError(line: line, message: "'ascharacter' reads a character from a whole number — code points are counted in whole numbers — but it was given \(formatNumber(number)).")
            }
            if number < 0 || number > 1114111 || (number >= 55296 && number <= 57343) {
                throw NiflaError(line: line, message: "No character stands at the code point \(formatNumber(number)). Code points run from 0 to 1114111, and the numbers from 55296 to 57343 never stand alone as characters.")
            }
            return .text(String(Character(Unicode.Scalar(UInt32(number))!)))

        case "codepoints":
            // Stone 70: every code point of a text, in
            // order — the whole list of points, where
            // 'codepoint' could give only one. Any text
            // answers, long or short: a character
            // written with more than one point (a letter
            // and its accent standing apart) gives all
            // of its points, and empty text gives an
            // empty list. Nothing is refused but a
            // value that is not text at all.
            guard case .text(let text) = args[0] else {
                throw NiflaError(line: line, message: "'codepoints' needs some text to read the code points of, but it was given \(args[0].described).")
            }
            return .list(NiflaList(items: text.unicodeScalars.map { Value.number(Double($0.value)) }))

        case "wholediv":
            // Stone 30: dividing into whole numbers —
            // the whole part of the quotient, the
            // fraction dropped toward zero. The work
            // the self-made feather checker does by
            // hand in its 'floordiv', given a single
            // word at last.
            let first = try wholeDivNumber(args[0], tool: name, role: "a whole number to divide", line: line)
            let second = try wholeDivNumber(args[1], tool: name, role: "a whole number to divide by", line: line)
            if second == 0 {
                throw NiflaError(line: line, message: "I can't divide by zero. Dividing needs a second number that isn't zero.")
            }
            let quotient = wholeQuotient(abs(first), abs(second))
            if quotient == 0 {
                return .number(0)
            }
            return .number((first < 0) != (second < 0) ? -quotient : quotient)

        case "leftover":
            // Stone 31: what a dividing leaves — the
            // rest of the divided number after the
            // divisor has been taken out of it
            // 'wholediv' times, carrying the divided
            // number's sign. Counted in the open until
            // this stone, as n - wholediv(n, d) * d —
            // the self-made feather checker counts it
            // so at every limb of its reckoning.
            let first = try wholeDivNumber(args[0], tool: name, role: "a whole number to divide", line: line)
            let second = try wholeDivNumber(args[1], tool: name, role: "a whole number to divide by", line: line)
            if second == 0 {
                throw NiflaError(line: line, message: "I can't divide by zero. Dividing needs a second number that isn't zero.")
            }
            let rest = wholeRest(abs(first), abs(second))
            if rest == 0 {
                return .number(0)
            }
            return .number(first < 0 ? -rest : rest)

        case "rounddown", "roundup":
            // Stone 32: rounding a number to a whole
            // number — the whole number at or below it
            // (rounddown) or at or above it (roundup).
            // Until this stone the language had no
            // rounding word at all: the whole-number
            // tools refuse fractions, and finding the
            // whole number at or below one meant
            // reading its spoken form apart — the
            // self-host does exactly that, by hand, to
            // speak its rounding messages. A whole
            // number comes back unchanged, and past the
            // exact reach every number is already
            // whole, so the rounding is honest at
            // every size the language holds.
            guard case .number(let number) = args[0] else {
                throw NiflaError(line: line, message: "'\(name)' needs a number to round, but it was given \(args[0].described).")
            }
            return .number(name == "rounddown" ? number.rounded(.down) : number.rounded(.up))

        case "absolute":
            // Stone 34: a number's size, never below
            // nothing — below-zero numbers come back
            // with the sign lifted off, the rest come
            // back as they are, fractions keeping
            // their fraction. The word was first built
            // by hand as 'absn' in the Cardnull OS
            // calculator feather — a bare-metal guest,
            // which is why this word stands on every
            // door at once, bare metal included.
            guard case .number(let number) = args[0] else {
                throw NiflaError(line: line, message: "'absolute' needs a number to take the size of, but it was given \(args[0].described).")
            }
            return .number(abs(number))

        case "smallest", "largest":
            // Stone 35: choosing between two numbers —
            // the smaller of the two, or the larger.
            // The Cardnull OS kernel spells this choice
            // out by hand wherever it keeps a window on
            // the desktop, two 'if's at a time, window
            // after window; together the pair is also
            // the clamp the kernel keeps writing:
            // largest(0, smallest(place, limit)) holds
            // a number between two bounds. Any numbers
            // may be chosen between, fractions included;
            // when the two are equal, that number is
            // the answer either way.
            guard case .number(let first) = args[0] else {
                throw NiflaError(line: line, message: "'\(name)' needs numbers to choose between, but it was given \(args[0].described).")
            }
            guard case .number(let second) = args[1] else {
                throw NiflaError(line: line, message: "'\(name)' needs numbers to choose between, but it was given \(args[1].described).")
            }
            return .number(name == "smallest" ? min(first, second) : max(first, second))

        case "writefile":
            guard case .text(let path) = args[0] else {
                throw NiflaError(line: line, message: "'writefile' needs the name of a file, as text, but it was given \(args[0].described).")
            }
            guard case .text(let text) = args[1] else {
                throw NiflaError(line: line, message: "'writefile' writes some text to a file, but it was given \(args[1].described) to write.")
            }
            do {
                try text.write(toFile: path, atomically: true, encoding: .utf8)
            } catch {
                throw NiflaError(line: line, message: "I couldn't write the file '\(path)'. Check that the folder is there and the name is right, and try again.")
            }
            return .number(Double(text.count))

        case "arguments":
            return .list(NiflaList(items: programArguments.map { Value.text($0) }))

        case "runprogram":
            // Stone 71: running another program and
            // taking what it writes as the answer — the
            // sending pair to 'arguments', which receives
            // the words a program was run with. The
            // program is found the way a shell finds it:
            // a name carrying a '/' is the path it says;
            // a plain name is looked for in the folders
            // the PATH names, in order. What the program
            // writes on its standard output is the answer,
            // read as UTF-8 — a run of bytes that is not
            // a letter stands as the replacement mark, the
            // reading 'astext' keeps. What it writes on
            // its error stream is not part of the answer
            // and is let go. A program that cannot be
            // started, and a program that ends with a
            // number other than 0, are plain refusals,
            // and 'attempt' can catch them both.
            guard case .text(let program) = args[0] else {
                throw NiflaError(line: line, message: "'runprogram' needs the name of a program, as text, but it was given \(args[0].described).")
            }
            guard case .list(let list) = args[1] else {
                throw NiflaError(line: line, message: "'runprogram' needs a list of words to hand the program, but it was given \(args[1].described).")
            }
            var words: [String] = []
            for item in list.items {
                guard case .text(let word) = item else {
                    throw NiflaError(line: line, message: "'runprogram' hands a program its words as text, but the list holds \(item.described).")
                }
                words.append(word)
            }
            var path = program
            if !program.contains("/") {
                path = ""
                let folders = ProcessInfo.processInfo.environment["PATH"] ?? ""
                for folder in folders.split(separator: ":", omittingEmptySubsequences: false) {
                    let candidate = folder.isEmpty ? program : "\(folder)/\(program)"
                    if FileManager.default.isExecutableFile(atPath: candidate) {
                        path = candidate
                        break
                    }
                }
            }
            guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else {
                throw NiflaError(line: line, message: "I couldn't start the program '\(program)'. Check the name and try again.")
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = words
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                throw NiflaError(line: line, message: "I couldn't start the program '\(program)'. Check the name and try again.")
            }
            // The output is read to its end before the
            // wait: a program that writes more than a
            // pipe can hold would otherwise stop against
            // the full pipe and never finish.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw NiflaError(line: line, message: "'runprogram' ran '\(program)', but it ended with \(process.terminationStatus), not 0.")
            }
            return .text(String(decoding: data, as: UTF8.self))

        case "sayerr":
            let spoken = args[0].spoken
            FileHandle.standardError.write(Data((spoken + "\n").utf8))
            return .number(Double(spoken.count + 1))

        case "exitwith":
            guard case .number(let code) = args[0] else {
                throw NiflaError(line: line, message: "'exitwith' ends the program with a number as its parting word to the system, but it was given \(args[0].described).")
            }
            guard code == code.rounded() && code >= 0 && code <= 255 else {
                throw NiflaError(line: line, message: "'exitwith' needs a whole number from 0 to 255, but it was given \(formatNumber(code)).")
            }
            fflush(stdout)
            exit(Int32(code))

        case "removeat":
            guard case .list(let list) = args[0] else {
                throw NiflaError(line: line, message: "'removeat' takes an item out of a list, but it was given \(args[0].described) to take from.")
            }
            let index = try itemNumber(args[1], line: line)
            if list.items.isEmpty {
                throw NiflaError(line: line, message: "This list has no items yet, so there is no item \(index) to remove.")
            }
            guard index >= 0 && index < list.items.count else {
                throw NiflaError(line: line, message: "This list has \(list.items.count) items, numbered 0 to \(list.items.count - 1), but I was asked to remove item \(index).")
            }
            return list.items.remove(at: index)

        case "insertat":
            guard case .list(let list) = args[0] else {
                throw NiflaError(line: line, message: "'insertat' puts an item into a list, but it was given \(args[0].described) to put into.")
            }
            let index = try itemNumber(args[1], line: line)
            guard index >= 0 && index <= list.items.count else {
                throw NiflaError(line: line, message: "This list has \(list.items.count) items, so a new item can be put in at numbers 0 to \(list.items.count), but I was asked for number \(index).")
            }
            list.items.insert(args[2], at: index)
            return .list(list)

        case "sorted":
            guard case .list(let list) = args[0] else {
                throw NiflaError(line: line, message: "'sorted' sorts a list, but it was given \(args[0].described) to sort.")
            }
            return .list(NiflaList(items: try sortedItems(list.items, line: line)))

        case "fieldnames":
            guard case .object(let object) = args[0] else {
                throw NiflaError(line: line, message: "'fieldnames' lists the field names of an object, as a list of text, but it was given \(args[0].described).")
            }
            return .list(NiflaList(items: object.fieldNames.map { Value.text($0) }))

        case "removefield":
            guard case .object(let object) = args[0] else {
                throw NiflaError(line: line, message: "'removefield' takes a field out of an object, but it was given \(args[0].described) to take from.")
            }
            guard case .text(let fieldName) = args[1] else {
                throw NiflaError(line: line, message: "'removefield' needs the name of a field, as text, but it was given \(args[1].described).")
            }
            guard let removed = object.remove(fieldName) else {
                throw missingFieldError(object: object, field: fieldName, line: line)
            }
            return removed

        default:
            throw NiflaError(line: line, message: "I don't know a tool called '\(name)'.")
        }
    }

    // The items of a list in sorted order (Stone 10), as a new
    // list's items — the runtime's mirror of the interpreter's.
    private func sortedItems(_ items: [Value], line: Int) throws -> [Value] {
        guard let first = items.first else { return [] }
        switch first {
        case .number:
            for (index, item) in items.enumerated() {
                guard case .number = item else {
                    throw NiflaError(line: line, message: "'sorted' needs every item in the list to be the same kind — numbers with numbers, text with text — but item \(index) is \(item.described), while the first item is \(first.described).")
                }
            }
            return items.sorted { a, b in
                guard case .number(let x) = a, case .number(let y) = b else { return false }
                return x < y
            }
        case .text:
            for (index, item) in items.enumerated() {
                guard case .text = item else {
                    throw NiflaError(line: line, message: "'sorted' needs every item in the list to be the same kind — numbers with numbers, text with text — but item \(index) is \(item.described), while the first item is \(first.described).")
                }
            }
            return items.sorted { a, b in
                guard case .text(let x) = a, case .text(let y) = b else { return false }
                return x < y
            }
        default:
            throw NiflaError(line: line, message: "'sorted' can sort a list of numbers or a list of text, but this list starts with \(first.described).")
        }
    }

    // A whole-number check for the counting tools ('part').
    private func wholeCount(_ value: Value, what: String, line: Int) throws -> Int {
        guard case .number(let number) = value else {
            throw NiflaError(line: line, message: "\(what) must be a number, but I was given \(value.described).")
        }
        guard number == number.rounded() && abs(number) < 1e15 else {
            throw NiflaError(line: line, message: "\(what) must be a whole number, but I was given \(formatNumber(number)).")
        }
        return Int(number)
    }

    private func closestFieldName(to name: String, in object: NiflaObject) -> String? {
        var best: (name: String, distance: Int)? = nil
        for candidate in object.fieldNames where candidate != name {
            let distance = editDistance(name, candidate)
            if distance <= 2 && (best == nil || distance < best!.distance) {
                best = (candidate, distance)
            }
        }
        return best?.name
    }

    private func closestName(to name: String, in scope: Scope) -> String? {
        var best: (name: String, distance: Int)? = nil
        for candidate in scope.allNames() where candidate != name {
            let distance = editDistance(name, candidate)
            if distance <= 2 && (best == nil || distance < best!.distance) {
                best = (candidate, distance)
            }
        }
        return best?.name
    }
}
