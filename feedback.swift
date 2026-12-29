// Learning from the user's corrections. Everything here stays in the ChatFix folder:
//   wrong.txt   messages the user marked as wrong with Control-Z
//   undone.txt  words whose fix was taken back, and how many times in a row
//   ignore.txt  words to leave alone; a word undone often enough is added here
import Foundation

let wrongFile = folder.appendingPathComponent("wrong.txt")
let undoneFile = folder.appendingPathComponent("undone.txt")
let undosToLearn = 3
var flash: (String) -> Void = { _ in }      // shows a short note in the menu bar

/// Adds text to a file only this user can read.
func append(_ text: String, to file: URL) -> Bool {
    if !FileManager.default.fileExists(atPath: file.path) {
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }
    guard let h = try? FileHandle(forWritingTo: file) else { return false }
    defer { try? h.close() }
    do { try h.seekToEnd(); try h.write(contentsOf: Data(text.utf8)); return true } catch { return false }
}

func saveWrong(_ typed: String, _ shown: String) {
    let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd HH:mm"
    let result = typed == shown ? "(no change)" : shown.trimmingCharacters(in: .whitespaces)
    let ok = append("\(day.string(from: Date()))\ntyped:   \(typed.trimmingCharacters(in: .whitespaces))\nchatfix: \(result)\n\n", to: wrongFile)
    log(ok ? "marked wrong" : "could not save to wrong.txt")
    flash(ok ? "Saved" : "Not saved")
}

/// The words that were swapped one for one, ignoring capitals and punctuation.
func swaps(_ typed: String, _ shown: String) -> [(from: String, to: String)] {
    changes(plainWords(typed), plainWords(shown)).flatMap { c in
        c.old.count == c.new.count ? zip(c.old, c.new).map { (from: $0, to: $1) }
            : [(from: "", to: "")]      // a split or joined word: counts as a change, blames nobody
    }
}

/// An undo takes back a whole message, so most of its fixes were probably fine.
/// Blames the only swapped word, or real words that were swapped for others.
func blamed(_ typed: String, _ shown: String) -> [String] {
    let all = swaps(typed, shown)
    return all.map(\.from).filter { w in
        w.count >= 3 && w.allSatisfy { $0.isLetter || $0 == "'" } && contractions[w] == nil && !ignored.contains(w)
            && (all.count == 1 || isWord(w))
    }
}

func loadUndone() -> [String: Int] {
    let s = (try? String(contentsOf: undoneFile, encoding: .utf8)) ?? ""
    return s.split(separator: "\n").reduce(into: [:]) { d, row in
        let p = row.split(separator: " ")
        if p.count == 2, let n = Int(p[1]) { d[String(p[0])] = n }
    }
}

func saveUndone(_ d: [String: Int]) {
    let s = d.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)\n" }.joined()
    try? Data(s.utf8).write(to: undoneFile, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: undoneFile.path)
}

/// Called when the user takes a message's fixes back.
func countUndo(_ typed: String, _ shown: String) {
    let words = Set(blamed(typed, shown))
    guard !words.isEmpty else { return }
    var d = loadUndone()
    for w in words {
        d[w, default: 0] += 1
        guard d[w]! >= undosToLearn, append("\n\(w)\n", to: folder.appendingPathComponent("ignore.txt")) else { continue }
        d[w] = nil
        reloadIgnored()
        log("learned a word")
        flash("Learned \(w)")
    }
    saveUndone(d)
}

/// Called when a message is sent with its fixes: those fixes were wanted.
func countKept(_ typed: String, _ shown: String) {
    var d = loadUndone()
    let before = d.count
    for s in swaps(typed, shown) { d[s.from] = nil }
    if d.count != before { saveUndone(d) }
}
