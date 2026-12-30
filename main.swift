// ChatFix: autocorrect for the chat box of the Claude desktop app, and for the
// notes, journal and Claude question of Notch Hub.
// Uses the spell checker built into macOS. Typed text stays in memory, for the
// message being typed and the one before it. It is never sent anywhere, and only
// what the user marks with Control-Z is saved (see feedback.swift).
import AppKit
import ApplicationServices

#if TESTING
let settings = UserDefaults(suiteName: "local.chatfix.test")!
let claudeID = "com.local.chatfix.testbox", notchID = "com.local.chatfix.testnotch"
let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHATFIX_DIR"]!)     // never the real one
#else
let settings = UserDefaults(suiteName: "local.chatfix")!        // shared by all builds, whose IDs differ
let claudeID = "com.anthropic.claudefordesktop", notchID = "local.notchhub"
let folder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/ChatFix")
#endif
let checker = NSSpellChecker.shared
let trailing = Set(".,?!;:")

func loadIgnored() -> Set<String> {
    let s = (try? String(contentsOf: folder.appendingPathComponent("ignore.txt"), encoding: .utf8)) ?? ""
    return Set(s.split(whereSeparator: \.isWhitespace).map { $0.lowercased() })
}
var ignored = loadIgnored()
func reloadIgnored() { ignored = loadIgnored(); answers = [:]; wordAnswers = [:] }

/// Edit distance where swapping two neighbouring letters counts as one edit.
func distance(_ x: String, _ y: String) -> Int {
    let a = Array(x), b = Array(y)
    var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 0...a.count { d[i][0] = i }
    for j in 0...b.count { d[0][j] = j }
    for i in stride(from: 1, through: a.count, by: 1) {
        for j in stride(from: 1, through: b.count, by: 1) {
            d[i][j] = min(d[i-1][j] + 1, d[i][j-1] + 1, d[i-1][j-1] + (a[i-1] == b[j-1] ? 0 : 1))
            if i > 1, j > 1, a[i-1] == b[j-2], a[i-2] == b[j-1] { d[i][j] = min(d[i][j], d[i-2][j-2] + 1) }
        }
    }
    return d[a.count][b.count]
}

let contractions = ["i": "I", "colr": "color", "haeder": "header", "wen": "when", "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't",
                    "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't", "arent": "aren't",
                    "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't", "havent": "haven't",
                    "thats": "that's", "whats": "what's", "youre": "you're", "theyre": "they're"]

let keyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
func neighbours(_ a: Character, _ b: Character) -> Bool {
    func spot(_ c: Character) -> (Double, Double)? {
        for (r, row) in keyRows.enumerated() { if let i = Array(row).firstIndex(of: c) { return (Double(i) + Double(r) * 0.4, Double(r)) } }
        return nil
    }
    guard let p = spot(a), let q = spot(b) else { return false }
    return abs(p.0 - q.0) <= 1.1 && abs(p.1 - q.1) <= 1
}

/// How likely a single slip explains the typo; lower is likelier, 9 is "more than one slip".
func slip(_ typed: String, _ word: String) -> Double {
    let t = typed.lowercased(), w = word.lowercased()
    guard distance(t, w) == 1 else { return 9 }
    if squeeze(t) == squeeze(w) { return 0.8 }            // runing, running
    if w.count == t.count + 1 { return 0.9 }              // coner, corner
    if w.count < t.count { return 1 }                     // nexrt, next
    let d = zip(t, w).filter { $0 != $1 }
    return d.count == 2 || neighbours(d[0].0, d[0].1) ? 1 : 1.6
}

/// The word with doubled letters written once.
func squeeze(_ s: String) -> String {
    s.lowercased().reduce(into: "") { if $0.last != $1 { $0.append($1) } }
}

/// Returns the fixed token, or nil to leave it as typed. Remembers its answers,
/// as the spell checker is slow and the same words come by on every check.
var answers: [String: String?] = [:]
func fix(_ token: String) -> String? {
    if let known = answers[token] { return known }
    if answers.count > 5000 { answers = [:] }
    let answer = lookUp(token)
    answers[token] = .some(answer)
    return answer
}

func lookUp(_ token: String) -> String? {
    var core = token, tail = ""
    while let c = core.last, trailing.contains(c) { tail = String(c) + tail; core.removeLast() }
    if let c = contractions[core.lowercased()], !ignored.contains(core.lowercased()) {
        return (core.first!.isUppercase ? c.prefix(1).uppercased() + c.dropFirst() : c) + tail
    }
    guard core.count >= 3, core.allSatisfy({ ($0.isLetter && $0.isASCII) || $0 == "'" }),
          !core.dropFirst().contains(where: \.isUppercase),   // skips acronyms and camelCase
          !ignored.contains(core.lowercased()) else { return nil }
    let all = NSRange(location: 0, length: core.utf16.count)
    guard checker.checkSpelling(of: core, startingAt: 0, language: "en", wrap: false,
                                inSpellDocumentWithTag: 0, wordCount: nil).length > 0 else { return nil }
    let first = checker.correction(forWordRange: all, in: core, language: "en", inSpellDocumentWithTag: 0)
    let every = checker.guesses(forWordRange: all, in: core, language: "en", inSpellDocumentWithTag: 0) ?? []
    if let name = every.first(where: { $0.lowercased() == core.lowercased() }) { return name + tail }   // france, France
    let guesses = every
        .filter { !$0.contains(" ") && !$0.contains("-") && ($0 == $0.lowercased() || core.first!.isUppercase) }
    // Trust the system's pick, unless a doubled or missing letter explains the
    // typo better than swapping in a letter from across the keyboard.
    var best = first
    if let f = first {
        let cost = slip(core, f)
        if let g = guesses.first(where: { slip(core, $0) == 0.8 }), cost >= 1, cost < 9 { best = g }
        else if cost == 1.6, let g = guesses.first(where: { slip(core, $0) == 0.9 }) { best = g }
    } else if core.count >= 5 {
        best = guesses.filter { slip(core, $0) < 9 }.enumerated()
            .min { (slip(core, $0.element), $0.offset) < (slip(core, $1.element), $1.offset) }?.element
    }
    guard let b = best, b != core else { return nil }
    return b + tail
}

if CommandLine.arguments.contains("--test") {
    for w in CommandLine.arguments.dropFirst(2) { print("\(w) -> \(fix(w) ?? "(left alone)")") }
    exit(0)
}

#if TESTING
if let mode = CommandLine.arguments.dropFirst().first, ["--sentences", "--stream", "--bench", "--prep", "--blame"].contains(mode) {
    Task { @MainActor in
        var times: [Double] = [], prepTimes: [Double] = [], wordTimes: [Double] = []
        while let t = readLine() {
            if mode == "--blame" {      // typed|shown
                let p = t.components(separatedBy: "|"); print("\(t)  =>  \(blamed(p[0], p[1]))"); continue
            }
            if mode == "--prep" { print(prepare(t)); continue }     // own rules only
            if mode == "--stream" {     // shows the guess after each word
                let w = t.split(separator: " "); var last = ""
                print("typed: \(t)")
                for n in stride(from: 3, through: w.count, by: 1) {
                    if let o = await fixSentence(w.prefix(n).joined(separator: " ")), o != last { print("  \(n): \(o)"); last = o }
                }
                continue
            }
            if mode == "--bench" {      // words arrive one by one, as in real typing
                let w = t.split(separator: " ")
                for n in 1...w.count { let a = Date(); _ = prepare(w.prefix(n).joined(separator: " ")); wordTimes.append(Date().timeIntervalSince(a)) }
            }
            if mode == "--bench" { try? await Task.sleep(nanoseconds: 250_000_000) }     // a typist's gap
            let prep = Date(); _ = prepare(t); prepTimes.append(Date().timeIntervalSince(prep))
            let start = Date(), out = await fixSentence(t)
            times.append(Date().timeIntervalSince(start))
            // When the model's answer is refused, the box keeps the single-word fixes.
            print(out ?? t.split(separator: " ").map { fix(String($0)) ?? String($0) }.joined(separator: " "))
        }
        if mode == "--bench" {
            times.sort(); prepTimes.sort(); wordTimes.sort()
            FileHandle.standardError.write(String(format: "time: typical %.2fs, slowest %.2fs (own rules per new word: typical %.0fms, 95%% under %.0fms, slowest %.0fms)\n", times[times.count / 2], times.last!, wordTimes[wordTimes.count / 2] * 1000, wordTimes[wordTimes.count * 95 / 100] * 1000, wordTimes.last! * 1000).data(using: .utf8)!)
        }
        exit(0)
    }
    dispatchMain()
}
#endif

setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)") }

var token = ""
var known = true                    // false when the caret may be inside a word
var paused = false
var sentencesOn = settings.object(forKey: "sentences") as? Bool ?? true
// Text typed since the caret was last at a known place: as it now reads in the
// chat box, and as the user typed it before any fixes.
var line = "", raw = ""
var epoch = 0                       // goes up when the message starts over
var busy = false, again = false
var edits = 0                       // goes up with every key, to spot stale results
var checked = ""                    // text already looked at
var frozen = false                  // set by Command-Z: leave this message alone
var takenBack: (typed: String, shown: String)?      // this message before Command-Z
var lastSent: (typed: String, shown: String)?       // so Control-Z works just after sending
var marked = false                  // this message is already saved as wrong
var pauseTimer: Timer?
let mark: Int64 = 0x43464958        // tags our own key events
var injecting = 0, batch = 0
var held: [CGEvent] = []
var tap: CFMachPort?
var send: (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }
#if TESTING
var pretend: PretendMac?            // stands in for the keyboard and the text boxes
#endif
var axReady: Set<pid_t> = []
var keyPID: pid_t = 0, keyApp: String?      // the app that got the last key
var injectPID: pid_t = 0                    // the only app our own keys may reach
var lastSeen = ""

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

func focused(_ pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
    let e = f as! AXUIElement
    AXUIElementSetMessagingTimeout(e, 0.15)
    return e
}

/// Notch Hub: its text areas and the "Ask Claude" field, but not the song search.
func isNotchBox(_ role: String?, _ hint: String?) -> Bool {
    role == "AXTextArea" || role == "AXTextField" && (hint ?? "").hasPrefix("Ask Claude")
}

func bundleID(_ pid: pid_t) -> String? {
    #if TESTING
    if let p = pretend { return p.boxes[pid]?.app }
    #endif
    return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
}

/// The text of the focused box up to the caret, or nil when text is selected or it can't be read.
func beforeCaret(_ pid: pid_t) -> String? {
    #if TESTING
    if let p = pretend { return p.boxes[pid].map { String($0.text.prefix($0.caret)) } }
    #endif
    guard let e = focused(pid), let all = attr(e, kAXValueAttribute) as? String,
          let r = attr(e, kAXSelectedTextRangeAttribute), CFGetTypeID(r) == AXValueGetTypeID() else { return nil }
    var caret = CFRange()
    guard AXValueGetValue(r as! AXValue, .cfRange, &caret), caret.length == 0, caret.location <= all.utf16.count else { return nil }
    return (all as NSString).substring(to: caret.location)
}

/// Notch Hub's boxes are native, and macOS may change text in them by itself
/// ("--" becomes a dash). True when the text before the caret still ends with `text`.
func stillReads(_ text: String, _ pid: pid_t) -> Bool {
    guard keyApp == notchID else { return true }
    guard let now = beforeCaret(pid) else { return false }
    let quotes: [Character: Character] = ["\u{2018}": "'", "\u{2019}": "'", "\u{201C}": "\"", "\u{201D}": "\"", "\u{a0}": " "]
    func plain(_ s: String) -> String { String(s.map { quotes[$0] ?? $0 }) }
    return plain(now).hasSuffix(plain(text))
}

/// True only for a multi-line text box that is not a terminal or code editor.
/// Anything that can't be identified counts as "no".
func inChatBox(_ pid: pid_t) -> Bool {
    #if TESTING
    if let p = pretend { return p.boxes[pid]?.isOpen ?? false }
    #endif
    if keyApp == notchID {
        return focused(pid).map { isNotchBox(attr($0, kAXRoleAttribute) as? String, attr($0, kAXPlaceholderValueAttribute) as? String) } ?? false
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return false }
    let e = f as! AXUIElement
    AXUIElementSetMessagingTimeout(e, 0.15)
    let role = attr(e, kAXRoleAttribute) as? String ?? "?"
    guard let classes = attr(e, "AXDOMClassList") as? [String] else { return false }
    let label = [attr(e, kAXDescriptionAttribute), attr(e, kAXTitleAttribute)].compactMap { $0 as? String }.joined(separator: " ")
    let what = (classes.joined(separator: " ") + " " + label).lowercased()
    let ok = role == "AXTextArea" && !["xterm", "terminal", "monaco", "inputarea", "cm-content", "cm-editor"].contains(where: what.contains)
    let seen = "\(role) allowed=\(ok) classes=\(classes.prefix(4).joined(separator: ","))"
    if seen != lastSeen { log("focus: \(seen)"); lastSeen = seen }
    return ok
}

func boxIsEmpty(_ pid: pid_t) -> Bool {
    #if TESTING
    if let p = pretend { return p.boxes[pid]?.text.isEmpty ?? false }
    #endif
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID(),
          let v = attr(f as! AXUIElement, kAXValueAttribute) as? String else { return false }
    return v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

/// Types a key. Until the last of our own keys has gone through, the user's keys
/// wait in `held`, so everything arrives in order.
func key(_ code: CGKeyCode, _ text: String?) {
    for down in [true, false] {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
        e.flags = []
        if let t = text { let u = Array(t.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
        e.setIntegerValueField(.eventSourceUserData, value: mark)
        if down { injecting += 1; injectPID = keyPID }
        send(e)
    }
}

func replace(_ old: String, with new: String) {
    let same = zip(old, new).prefix { $0 == $1 }.count
    for _ in 0..<(old.count - same) { key(51, nil) }
    var rest = new.dropFirst(same)
    while !rest.isEmpty { key(0, String(rest.prefix(16))); rest = rest.dropFirst(16) }
    batch += 1; let mine = batch        // never hold the keyboard for long
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if injecting > 0, mine == batch { releaseHeld() } }
}

func reset(known k: Bool) {
    token = ""; known = k
    line = ""; raw = ""; checked = ""; frozen = false; takenBack = nil; marked = false
    edits += 1; epoch += 1; pauseTimer?.invalidate()
}

/// Puts back what was typed, and leaves the rest of this message alone.
func takeBack() {
    let typed = raw, shown = line
    replace(shown, with: typed)
    line = typed; frozen = true; edits += 1; pauseTimer?.invalidate()
    token = String(typed.split(separator: " ", omittingEmptySubsequences: false).last ?? "")
    takenBack = (typed, shown)
    DispatchQueue.main.async { countUndo(typed, shown) }
}

/// Control-Z, "that was wrong": saves this message, or the one just sent, and takes its fixes back.
func markWrong() -> Bool {
    if marked { return true }
    guard let pair = takenBack ?? (raw.isEmpty ? lastSent : (typed: raw, shown: line)) else { return false }
    if line != raw, !frozen, stillReads(line, keyPID) { takeBack() }
    else if raw.isEmpty { lastSent = nil; DispatchQueue.main.async { countUndo(pair.typed, pair.shown) } }
    marked = !raw.isEmpty
    DispatchQueue.main.async { saveWrong(pair.typed, pair.shown) }
    return true
}

func releaseHeld() {
    injecting = 0
    let h = held; held = []
    h.forEach(send)
}

/// Starts a check once typing stops: 0.6 s after a finished word, 1.1 s otherwise.
func watchForPause(_ pid: pid_t) {
    pauseTimer?.invalidate()
    guard sentencesOn, !frozen else { return }
    let done = line.last.map { $0 == " " || trailing.contains($0) } ?? false
    pauseTimer = Timer.scheduledTimer(withTimeInterval: done ? 0.6 : 1.1, repeats: false) { _ in checkSentence(pid) }
}

/// Works out the whole message again from what was first typed, so a later word
/// can change an earlier guess, or change it back. Typing can go on meanwhile:
/// whatever is added after `shown` is kept as it is.
func checkSentence(_ pid: pid_t) {
    guard sentencesOn, !paused, !frozen else { return }
    if busy { again = true; return }
    let text = raw.trimmingCharacters(in: .whitespaces), shown = line, now = epoch
    let words = text.split(separator: " ")
    guard words.count >= 3, text.count <= 600, text != checked, !words.contains(where: { "/@".contains($0.first!) }),
          inChatBox(pid) else { return }
    checked = text; busy = true
    Task { @MainActor in
        let out = await fixSentence(text)
        busy = false
        if let out { apply(out, text, shown, now, pid) }
        if again { again = false; if line.hasSuffix(" ") { checkSentence(pid) } else { watchForPause(pid) } }
    }
}

func apply(_ out: String, _ text: String, _ shown: String, _ now: Int, _ pid: pid_t) {
    guard now == epoch, !paused, sentencesOn, !frozen, injecting == 0, line.hasPrefix(shown),
          keyPID == pid, inChatBox(pid) else { return }
    let tail = String(line.dropFirst(shown.count)), spaced = shown.hasSuffix(" ")
    if !spaced, let c = tail.first, c != " " { return }     // that last word was still being typed
    let before = line, after = out + (spaced ? " " : "") + tail
    if before != after {
        guard stillReads(before, pid) else { checked = ""; return }     // the next word tries again
        replace(before, with: after)
        line = after
        if tail.isEmpty, !spaced { token = String(after.split(separator: " ").last ?? "") }
        log("sentence fixed")
    }
    if text.count > 350, spaced {       // long message: settle this part, go on from here
        line = tail; raw = String(raw.dropFirst(text.count + 1)); checked = ""
    }
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    let pass = Unmanaged.passUnretained(event)
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
        reset(known: false); return pass
    }
    if event.getIntegerValueField(.eventSourceUserData) == mark {
        if type == .keyDown, injecting > 0 {
            injecting -= 1
            if injecting == 0 { DispatchQueue.main.async { releaseHeld() } }
        }
        let to = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        if to != 0, to != injectPID {       // the keyboard moved to another app meanwhile
            if type == .keyDown, !line.isEmpty { log("stopped keys meant for another app"); reset(known: false) }
            return nil
        }
        return pass
    }
    if injecting > 0, type == .keyDown, let copy = event.copy() { held.append(copy); return nil }
    if type != .keyDown { reset(known: true); return pass }
    // The notch panel gets keys while another app stays in front, so go by the key itself.
    let pid = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
    if pid != keyPID {
        keyPID = pid; keyApp = bundleID(pid)
        reset(known: true)
    }
    guard !paused, keyApp == claudeID || keyApp == notchID else { reset(known: true); return pass }
    if axReady.insert(pid).inserted {       // asks the app to expose its text boxes
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        DispatchQueue.main.async { _ = inChatBox(pid) }   // the first lookup is slow
    }
    let code = event.getIntegerValueField(.keyboardEventKeycode)
    let mods = event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate])
    if mods == .maskCommand, code == 6, line != raw, !frozen, stillReads(line, pid) {     // Command-Z: back to what was typed
        takeBack()
        return nil
    }
    if mods == .maskControl, code == 6, inChatBox(pid), markWrong() { return nil }     // in a terminal it means "suspend"
    if !event.flags.intersection([.maskCommand, .maskControl]).isEmpty { reset(known: false); return pass }

    edits += 1
    if code == 51 {
        guard !event.flags.contains(.maskAlternate), !line.isEmpty else {
            reset(known: false)
            let stamp = edits       // an emptied box is a clean start again
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { if stamp == edits, boxIsEmpty(pid) { known = true } }
            return pass
        }
        let same = raw == line
        let gone = line.removeLast()
        // Keep the memory of the first typing while both end alike.
        if same || raw.last != gone { raw = line } else { raw.removeLast() }
        if token.isEmpty { known = line.isEmpty || line.hasSuffix(" ") ; token = known ? "" : String(line.split(separator: " ").last ?? ""); known = true }
        else { token.removeLast() }
        watchForPause(pid)
        return pass
    }
    let isReturn = code == 36 || code == 76
    if code == 49 || isReturn {
        let word = token, usable = known
        token = ""; known = true
        let fixed = usable && !frozen && !word.isEmpty ? fix(word) : nil
        let apply = fixed != nil && inChatBox(pid) && stillReads(word, pid)
        if isReturn {
            if !raw.isEmpty, apply || inChatBox(pid) {
                let sent = (typed: raw, shown: apply ? String(line.dropLast(word.count)) + fixed! : line)
                if !frozen { DispatchQueue.main.async { countKept(sent.typed, sent.shown) } }
                lastSent = marked ? nil : takenBack ?? sent
            }
            reset(known: true)
            guard apply, let f = fixed else { return pass }
            replace(word, with: f)
            guard injecting > 0, let copy = event.copy() else { return pass }
            held.append(copy); return nil       // Return goes last
        }
        guard usable else { return pass }
        raw += " "
        if apply, let f = fixed { line = String(line.dropLast(word.count)) + f }
        line += " "
        watchForPause(pid)
        DispatchQueue.main.async { checkSentence(pid) }     // after this space has gone through
        guard apply, let f = fixed else { return pass }
        replace(word, with: f); key(49, " ")
        return nil
    }
    var n = 0
    var buf = [UniChar](repeating: 0, count: 8)
    event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &n, unicodeString: &buf)
    let s = String(utf16CodeUnits: buf, count: n)
    guard n > 0, let c = s.unicodeScalars.first, c.value >= 32, c.value != 127, !(0xF700...0xF8FF).contains(c.value) else {
        reset(known: false); return pass
    }
    token += s
    if known { line += s; raw += s; if raw.count == 6, sentencesOn { warmUp() }; watchForPause(pid) }
    return pass
}

final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let pauseItem = NSMenuItem(title: "Pause", action: #selector(toggle), keyEquivalent: "")
    let sentenceItem = NSMenuItem(title: "Fix whole sentences", action: #selector(toggleSentences), keyEquivalent: "")
    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.title = "Abc"
        showIcon(!settings.bool(forKey: "hideIcon"))
        let m = NSMenu()
        sentenceItem.state = sentencesOn ? .on : .off
        for i in [pauseItem, sentenceItem,
                  NSMenuItem(title: "Words to leave alone…", action: #selector(words), keyEquivalent: ""),
                  NSMenuItem(title: "Messages I marked wrong…", action: #selector(wrong), keyEquivalent: ""),
                  NSMenuItem(title: "Hide this icon", action: #selector(hideIcon), keyEquivalent: ""),
                  NSMenuItem(title: "Quit ChatFix", action: #selector(quit), keyEquivalent: "")] { i.target = self; m.addItem(i) }
        item.menu = m
        flash = { [item] note in
            item.button?.title = note
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { item.button?.title = "Abc" }
        }
        _ = fix("speling")          // loads the spell checker before the first real word
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        log("started, permission: \(AXIsProcessTrusted())")
        start()
    }
    func start() {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        if AXIsProcessTrusted(), let t = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: callback, userInfo: nil) {
            tap = t
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            log("watching the Claude chat box and Notch Hub")
        } else { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() } }
    }
    @objc func toggle() {
        paused.toggle(); reset(known: false)
        pauseItem.title = paused ? "Resume" : "Pause"
        item.button?.appearsDisabled = paused
        reloadIgnored()
    }
    @objc func toggleSentences() {
        sentencesOn.toggle(); settings.set(sentencesOn, forKey: "sentences")
        sentenceItem.state = sentencesOn ? .on : .off
    }
    func showIcon(_ on: Bool) { settings.set(!on, forKey: "hideIcon"); item.isVisible = on }
    @objc func hideIcon() { showIcon(false) }
    /// Opening ChatFix again from Applications brings a hidden icon back.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { showIcon(true); return false }
    @objc func words() { NSWorkspace.shared.open(folder.appendingPathComponent("ignore.txt")) }
    @objc func wrong() {
        if !FileManager.default.fileExists(atPath: wrongFile.path) {
            _ = append("When ChatFix gets a message wrong, press Control-Z. It is saved here.\n\n", to: wrongFile)
        }
        NSWorkspace.shared.open(wrongFile)
    }
    @objc func quit() { NSApp.terminate(nil) }
}
#if TESTING
if CommandLine.arguments.contains("--pretend") { runPretend(); RunLoop.main.run() }
#endif
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
