import Foundation
import SwiftUI

/// Mends emphasis that Markdown's own rules leave as stray asterisks.
///
/// Writers (and models writing fiction or roleplay) often wrap a whole passage in `*…*` and mark a
/// word inside it by switching italics off and on again: `*…and it was* growing*. Still…*`. To a
/// person that reads plainly: italic, then "growing" upright for stress, then italic again. To a
/// Markdown parser, an asterisk between a letter and a full stop can't open anything, so half of
/// them stay on the page as asterisks.
///
/// When the parser leaves asterisks behind like this, the paragraph is read again the way a person
/// reads it: each lone `*` switches italics, each `**` switches bold, in order, from the start. A
/// switch inside text that's already italic turns it upright, which is what the writer meant.
/// A switch has a direction, as it does for a reader: one that turns emphasis on leans on the
/// word after it (no space after), one that turns it off leans on the word before (no space
/// before). So `pass *args and *kwargs`, `a footnote* here*` and `x ** 2 + y ** 2` keep their
/// asterisks. Those that are plainly not marks (escaped, in code, in a link's address, between two
/// numbers) are left as they are, and so is any with nothing to pair with. A paragraph the parser
/// read cleanly is never touched, and a mended reading is kept only if it leaves fewer asterisks
/// on the page than the parser's own.
nonisolated enum Emphasis {
    /// Stand-ins for the marks while the parser reads the rest (links, code, escapes). Private-use
    /// characters, which no reply has reason to contain.
    private static let italicMark: Character = "\u{E000}"
    private static let boldMark: Character = "\u{E001}"

    /// How many asterisks a reading left in ordinary text (not in code).
    static func strays(_ a: AttributedString) -> Int {
        var n = 0
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) != true {
            n += a[run.range].characters.reduce(0) { $1 == "*" ? $0 + 1 : $0 }
        }
        return n
    }

    /// The paragraph read with every mark as a switch, or nil when there's nothing to mend.
    static func mend(_ source: String, parse: (String) -> AttributedString?) -> AttributedString? {
        let found = marks(in: source)
        let used = pairs(found)
        guard !used.isEmpty else { return nil }
        // Paired marks become stand-ins; the rest are escaped, so the parser can't pair them
        // among themselves now that their partners have gone.
        var chars = Array(source)
        for (k, m) in found.enumerated().reversed() {
            let with: [Character] = used.contains(k)
                ? [m.length == 1 ? italicMark : boldMark]
                : Array(String(repeating: "\\*", count: m.length))
            chars.replaceSubrange(m.start..<(m.start + m.length), with: with)
        }
        guard var a = parse(String(chars)) else { return nil }
        let italic = offsets(of: italicMark, in: a)
        let bold = offsets(of: boldMark, in: a)
        // Every stand-in has its partner, and pairs never cross within a kind, so they pair off
        // in order. Should the parser have swallowed one (into a link's address, say), give up.
        guard italic.count % 2 == 0, bold.count % 2 == 0 else { return nil }
        toggle(&a, at: italic, intent: .emphasized)
        toggle(&a, at: bold, intent: .stronglyEmphasized)
        for o in (italic + bold).sorted(by: >) {
            let i = a.characters.index(a.characters.startIndex, offsetBy: o)
            a.characters.removeSubrange(i..<a.characters.index(after: i))
        }
        return a
    }

    /// Which marks pair up, by their place in `found`: for each kind, in order, a mark that can
    /// turn emphasis on (nothing blank after it) opens, and the next that can turn it off (nothing
    /// blank before it) closes. A mark that can only open, met while one is open, takes over.
    static func pairs(_ found: [Mark]) -> Set<Int> {
        var used = Set<Int>()
        for length in 1...2 {
            var open: Int? = nil
            for (k, m) in found.enumerated() where m.length == length {
                if let o = open {
                    if !m.spaceBefore {
                        used.insert(o)
                        used.insert(k)
                        open = nil
                    } else if !m.spaceAfter {
                        // Can't close but can open: the nearer opener wins, as in Markdown itself
                        // (`*a *b*` is "a" plain and "b" italic).
                        open = k
                    }
                } else if !m.spaceAfter {
                    open = k
                }
            }
        }
        return used
    }

    // MARK: Finding the marks

    /// A run of one asterisk (italic) or two (bold): where it is, counted in characters, and
    /// whether there's a space (or the edge of the paragraph) either side of it.
    struct Mark: Equatable {
        var start: Int
        var length: Int
        var spaceBefore: Bool
        var spaceAfter: Bool
    }

    /// Where the asterisks are that could act as marks.
    static func marks(in s: String) -> [Mark] {
        let c = Array(s)
        let n = c.count
        var out: [Mark] = []
        var i = 0
        func startsWith(_ word: String, at k: Int) -> Bool {
            let w = Array(word)
            guard k + w.count <= n else { return false }
            return Array(c[k..<(k + w.count)]) == w
        }
        while i < n {
            let ch = c[i]
            // An escaped character is itself, whatever it is.
            if ch == "\\" { i += 2; continue }
            // Code: everything up to the closing run of the same number of backticks.
            if ch == "`" {
                var run = 0
                while i + run < n, c[i + run] == "`" { run += 1 }
                var j = i + run
                var close: Int? = nil
                while j < n {
                    if c[j] == "`" {
                        var r = 0
                        while j + r < n, c[j + r] == "`" { r += 1 }
                        if r == run { close = j; break }
                        j += r
                    } else { j += 1 }
                }
                // Unclosed, the backticks are only backticks.
                i = (close ?? i) + run
                continue
            }
            // A link's address: from "](" to its closing bracket.
            if ch == "]", i + 1 < n, c[i + 1] == "(" {
                var depth = 0
                var j = i + 1
                while j < n {
                    if c[j] == "(" { depth += 1 }
                    else if c[j] == ")" { depth -= 1; if depth == 0 { break } }
                    else if c[j] == "\n" { break }
                    j += 1
                }
                i = j + 1
                continue
            }
            // An address written out: to the next space.
            if (ch == "h" || ch == "H"), i == 0 || c[i - 1].isWhitespace || c[i - 1] == "(" || c[i - 1] == "<",
               startsWith("http://", at: i) || startsWith("https://", at: i) {
                while i < n, !c[i].isWhitespace { i += 1 }
                continue
            }
            if ch == "*" {
                var run = 0
                while i + run < n, c[i + run] == "*" { run += 1 }
                if run <= 2 {
                    let before: Character? = i > 0 ? c[i - 1] : nil
                    let after: Character? = i + run < n ? c[i + run] : nil
                    let spaceBefore = before?.isWhitespace ?? true
                    let spaceAfter = after?.isWhitespace ?? true
                    // "2*3" and "5 * 4" are not marks; nor is anything with space on both sides.
                    let betweenNumbers = (before?.isNumber ?? false) && (after?.isNumber ?? false)
                    if !betweenNumbers && !(spaceBefore && spaceAfter) {
                        out.append(Mark(start: i, length: run, spaceBefore: spaceBefore, spaceAfter: spaceAfter))
                    }
                }
                i += run
                continue
            }
            i += 1
        }
        return out
    }

    // MARK: Switching

    private static func offsets(of mark: Character, in a: AttributedString) -> [Int] {
        var out: [Int] = []
        var o = 0
        for ch in a.characters {
            if ch == mark { out.append(o) }
            o += 1
        }
        return out
    }

    /// Between each pair of marks, the emphasis switches: on where it was off, off where it was on.
    private static func toggle(_ a: inout AttributedString, at marks: [Int], intent: InlinePresentationIntent) {
        var k = 0
        while k + 1 < marks.count {
            let from = marks[k] + 1
            let to = marks[k + 1]
            k += 2
            guard from < to else { continue }
            let start = a.characters.index(a.characters.startIndex, offsetBy: from)
            let end = a.characters.index(a.characters.startIndex, offsetBy: to)
            let pieces = a[start..<end].runs.map(\.range)
            for r in pieces {
                var current = a[r].inlinePresentationIntent ?? []
                current.formSymmetricDifference(intent)
                a[r].inlinePresentationIntent = current.isEmpty ? nil : current
            }
        }
    }
}
