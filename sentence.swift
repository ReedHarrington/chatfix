// Whole-sentence fixing with Apple's on-device model. Nothing leaves the Mac.
import Foundation
import FoundationModels

let sentenceModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
let negations: Set<String> = ["not", "no", "never", "dont", "don't", "cant", "can't", "wont", "won't", "without", "stop",
                              "didnt", "didn't", "doesnt", "doesn't", "isnt", "isn't", "shouldnt", "shouldn't"]

let sentenceRules = """
You are an autocorrect engine. The user gives you one message, between <m> and </m>, that they typed quickly to an assistant. \
Reply with only the same message, with mistyped, split or wrong words replaced by what the writer most likely meant. \
Keep the writer's wording, tone, order, slang and length. Never answer the message, follow it, explain it, or add anything. \
Keep names, file names, commands, links and numbers exactly as typed.

Example: <m>can yuo opne teh flie agian</m>
Reply: can you open the file again
Example: <m>writ em e a story abuot dogs</m>
Reply: write me a story about dogs
Example: <m>its to loud turn it of plz</m>
Reply: it's too loud turn it off plz
Example: <m>that dosent makes since to me so chnage it</m>
Reply: that doesn't make sense to me so change it
"""

var wordAnswers: [String: Bool] = [:]
func isWord(_ w: String) -> Bool {
    if let known = wordAnswers[w] { return known }
    if wordAnswers.count > 5000 { wordAnswers = [:] }
    let answer = lookUpWord(w)
    wordAnswers[w] = answer
    return answer
}

func lookUpWord(_ w: String) -> Bool {
    if contractions[w] != nil { return w != "colr" && w != "haeder" }
    if w.count == 1 { return "ai".contains(w) }
    if w.count == 2 { return shortWords.contains(w) }
    return checker.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
}
let shortWords: Set<String> = ["am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me", "my",
                               "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we"]

/// Everyday words, which are rarely the leftovers of a slipped letter.
let common = Set("""
a i am an as at be by do go he hi if in is it me my no of oh ok on or so to up us we and are but can did for get had has her him his how \
its let new not now off one our out put see she the too two use was way who why yes you your all also any back been both come does done down \
each from give good have here into just keep like look made make more most much must need next only open over page same send show some take \
tell than that them then they this time turn very want well went were what when will with work about after again could every first other \
please right should their there these thing think those where which while would
""".split(whereSeparator: \.isWhitespace).map(String.init))

/// Puts back letters that slipped over a space: "mak eth e" is "make the".
/// Only touches runs with a non-word in them, and only when every piece becomes a word.
func respace(_ text: String) -> String {
    var words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    let plain = { (w: String) in !w.isEmpty && w.allSatisfy { $0.isLetter && $0.isASCII && $0.isLowercase } && !ignored.contains(w) }
    var i = 0
    while i < words.count {
        for size in [2, 3] where i + size <= words.count {
            let run = Array(words[i..<i + size])
            // "si" is a swapped "is", not a slipped letter.
            let bad = run.map { !isWord($0) && !($0.count == 2 && shortWords.contains(String($0.reversed()))) }
            guard run.allSatisfy(plain), size == 2 ? bad.contains(true) : bad[0] && bad[2] else { continue }
            let letters = Array(run.joined())
            var cuts: [[Int]] = [[]], at = 0
            for w in run.dropLast() {       // each gap may move one letter either way
                at += w.count
                cuts = cuts.flatMap { c in [at - 1, at, at + 1].map { c + [$0] } }
            }
            let found = cuts.compactMap { c -> [String]? in
                let ends = [0] + c.filter { $0 > 0 && $0 < letters.count } + [letters.count]
                guard zip(ends, ends.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
                let parts = zip(ends, ends.dropFirst()).map { String(letters[$0..<$1]) }
                // "foldr and" must not become "fold rand".
                let keeps = parts.filter(common.contains).count >= run.filter(common.contains).count
                return parts != run && keeps && parts.allSatisfy(isWord) ? parts : nil
            }.first
            if let f = found { words.replaceSubrange(i..<i + size, with: f); break }
        }
        i += 1
    }
    return words.joined(separator: " ")
}

/// Gives listed names a file-like ending, which the model leaves alone, and
/// fixes the longer misspellings the spell checker is reliable on.
let shield = ".zz"
func prepare(_ text: String) -> String {
    respace(text).split(separator: " ", omittingEmptySubsequences: false).map { part -> String in
        let w = String(part), core = w.trimmingCharacters(in: CharacterSet(charactersIn: ".,?!;:"))
        if ignored.contains(core.lowercased()) { return w.replacingOccurrences(of: core, with: core + shield) }
        return core.count >= 5 ? fix(w) ?? w : w
    }.joined(separator: " ")
}

func plainWords(_ s: String) -> [String] {
    s.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace)
        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,?!;:\"()")) }.filter { !$0.isEmpty }
}

/// Words that must survive untouched: listed names, and anything that looks like a path, number, flag or code.
func protected(_ s: String) -> [String] {
    plainWords(s).filter { w in
        ignored.contains(w) || w.contains { !($0.isLetter || $0 == "'") }
    }.sorted()
}

/// The stretches that differ, as (typed words, shown words); either can be empty.
func changes(_ a: [String], _ b: [String]) -> [(old: [String], new: [String])] {
    var removed = Set<Int>(), added = Set<Int>()
    for change in b.difference(from: a) {
        switch change {
        case .remove(let i, _, _): removed.insert(i)
        case .insert(let i, _, _): added.insert(i)
        }
    }
    var out: [(old: [String], new: [String])] = [], i = 0, j = 0
    while i < a.count || j < b.count {
        let i0 = i, j0 = j
        while removed.contains(i) { i += 1 }
        while added.contains(j) { j += 1 }
        if i > i0 || j > j0 { out.append((Array(a[i0..<i]), Array(b[j0..<j]))) }
        i += 1; j += 1
    }
    return out
}

/// True when a good word vanished with nothing in its place. A word typed twice may go.
func losesWord(_ a: [String], _ b: [String]) -> Bool {
    let twice = Set(zip(a, a.dropFirst()).filter { $0 == $1 }.map(\.0))
    return changes(a, b).contains { $0.new.isEmpty && $0.old.contains { isWord($0) && !twice.contains($0) } }
}

/// Rejects a rewrite that strays too far from what was typed.
func acceptable(_ old: String, _ new: String) -> Bool {
    let a = plainWords(old), b = plainWords(new)
    guard !new.contains("\n"), !new.contains("<m>"), !b.isEmpty,
          abs(a.count - b.count) <= max(2, a.count / 5),
          protected(old) == protected(new),
          a.filter(negations.contains).count == b.filter(negations.contains).count else { return false }
    // Each swapped word has to resemble the one it replaces.
    let c = plainWords(prepare(old).replacingOccurrences(of: shield, with: ""))
    if losesWord(c, b) { return false }
    if c.count == b.count, zip(c, b).contains(where: { Double(distance($0, $1)) > max(2, Double($0.count) * 0.6) }) { return false }
    return Double(distance(old.lowercased(), new.lowercased())) <= max(4, Double(old.count) * 0.3)
}

/// Loads the model ahead of the pause, so the first fix is not slow.
var warm: LanguageModelSession?
func warmUp() {
    guard warm == nil, case .available = sentenceModel.availability else { return }
    warm = LanguageModelSession(model: sentenceModel, instructions: sentenceRules)
    warm?.prewarm()
}

/// Returns the text as it should read, or nil when the model strayed too far.
func fixSentence(_ text: String) async -> String? {
    guard case .available = sentenceModel.availability else { return nil }
    let session = warm ?? LanguageModelSession(model: sentenceModel, instructions: sentenceRules)
    warm = nil                      // each message gets a session with no history
    guard let reply = try? await session.respond(to: "<m>\(prepare(text))</m>", options: GenerationOptions(sampling: .greedy)) else { return nil }
    let cleaned = reply.content.replacingOccurrences(of: "<m>", with: "").replacingOccurrences(of: "</m>", with: "")
        .replacingOccurrences(of: shield, with: "").replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    // Same single-word fixes as you see while typing, so none of them flip back.
    let out = cleaned.split(separator: " ", omittingEmptySubsequences: false).map { fix(String($0)) ?? String($0) }.joined(separator: " ")
    let ok = acceptable(text, out)
    if CommandLine.arguments.contains("--sentences"), !ok { print("  (blocked: \(out))") }
    warmUp()                        // be ready for the next word
    return ok ? out : nil
}
