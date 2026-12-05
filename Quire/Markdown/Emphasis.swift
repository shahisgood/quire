import Foundation
import SwiftUI

/// Mends emphasis that Markdown's own rules leave as stray asterisks.
///
/// Writers (and models writing fiction or roleplay) often wrap a whole passage in `*…*` and mark a
/// word inside it by switching italics off and on again: `*…and it was* growing*. Still…*`. To a
/// person that reads plainly: italic, then "growing" upright for stress, then italic again. To a
/// Markdown parser, an asterisk between a letter and a full stop can't open anything, so half of
/// them stay on the page as asterisks. Unclosed bold (`**Note: …`) and bold with spaces inside
/// (`** word **`) end up the same way.
///
/// When the parser leaves asterisks behind like this, the paragraph is read again the way a person
/// reads it: each lone `*` switches italics, each `**` switches bold, in order, from the start. A
/// switch inside text that's already italic turns it upright, which is what the writer meant.
/// Asterisks that are plainly not marks (escaped, in code, in a link's address, between two
/// numbers, standing alone between spaces) are left as they are, and so is a last one with nothing
/// to pair with. A paragraph the parser read cleanly is never touched.
nonisolated enum Emphasis {
    /// Stand-ins for the marks while the parser reads the rest (links, code, escapes). Private-use
    /// characters, which no reply has reason to contain.
    private static let italicMark: Character = "\u{E000}"
    private static let boldMark: Character = "\u{E001}"

    /// The parser's reading left an asterisk in ordinary text (not in code).
    static func leftStars(_ a: AttributedString) -> Bool {
        for run in a.runs {
            if run.inlinePresentationIntent?.contains(.code) == true { continue }
            if a[run.range].characters.contains("*") { return true }
        }
        return false
    }

    /// The paragraph read with every mark as a switch, or nil when there's nothing to mend.
    static func mend(_ source: String, parse: (String) -> AttributedString?) -> AttributedString? {
        let found = marks(in: source)
        guard found.count >= 2 else { return nil }
        var chars = Array(source)
        for m in found.reversed() {
            chars.replaceSubrange(m.start..<(m.start + m.length), with: [m.length == 1 ? italicMark : boldMark])
        }
        guard var a = parse(String(chars)) else { return nil }
        let italic = offsets(of: italicMark, in: a)
        let bold = offsets(of: boldMark, in: a)
        toggle(&a, at: italic, intent: .emphasized)
        toggle(&a, at: bold, intent: .stronglyEmphasized)
        // Take the stand-ins out, from the end so earlier places don't move. A last one with no
        // partner goes back to being what it was.
        let loneItalic = italic.count % 2 == 1 ? italic.last : nil
        let loneBold = bold.count % 2 == 1 ? bold.last : nil
        for o in (italic + bold).sorted(by: >) {
            let i = a.characters.index(a.characters.startIndex, offsetBy: o)
            let r = i..<a.characters.index(after: i)
            if o == loneItalic { a.characters.replaceSubrange(r, with: "*") }
            else if o == loneBold { a.characters.replaceSubrange(r, with: "**") }
            else { a.characters.removeSubrange(r) }
        }
        return a
    }

    // MARK: Finding the marks

    /// Where the asterisks are that act as marks: runs of one (italic) or two (bold), with their
    /// place in the text, counted in characters.
    static func marks(in s: String) -> [(start: Int, length: Int)] {
        let c = Array(s)
        let n = c.count
        var out: [(start: Int, length: Int)] = []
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
                    // "2*3", "5 * 4", and a bullet at the start of a line are not marks.
                    let betweenNumbers = (before?.isNumber ?? false) && (after?.isNumber ?? false)
                    let alone = run == 1 && spaceBefore && spaceAfter
                    if !betweenNumbers && !alone { out.append((i, run)) }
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
