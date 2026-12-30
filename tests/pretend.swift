// Tests with a pretend keyboard and pretend text boxes. Nothing is shown and no real key is sent:
// events are made in memory and handed straight to the code that normally gets them from macOS.
#if TESTING
import AppKit

final class PretendMac {
    struct Box { var app: String; var isOpen = true; var text = ""; var caret = 0; var smartDash = false }
    var boxes: [pid_t: Box] = [:]
    var focus: pid_t = 0
    var queue: [CGEvent] = []

    /// Like macOS: names the app that has the keyboard, asks the callback, then delivers the key.
    func route(_ e: CGEvent) {
        e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(focus))
        guard callback(OpaquePointer(bitPattern: 1)!, e.type, e, nil) != nil, e.type == .keyDown else { return }
        deliver(e)
    }
    func deliver(_ e: CGEvent) {
        guard var b = boxes[focus] else { return }
        var i: String.Index { b.text.index(b.text.startIndex, offsetBy: b.caret) }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        if !e.flags.intersection([.maskCommand, .maskControl]).isEmpty { return }
        switch code {
        case 51: if b.caret > 0 { b.text.remove(at: b.text.index(before: i)); b.caret -= 1 }
        case 123: b.caret = max(0, b.caret - 1)
        case 124: b.caret = min(b.text.count, b.caret + 1)
        default:
            var n = 0; var u = [UniChar](repeating: 0, count: 32)
            e.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &n, unicodeString: &u)
            let s = code == 36 ? "\n" : String(utf16CodeUnits: u, count: n)
            b.text.insert(contentsOf: s, at: i); b.caret += s.count
            if b.smartDash, String(b.text.prefix(b.caret)).hasSuffix("--") {
                b.text.replaceSubrange(b.text.index(i, offsetBy: -2)..<i, with: "\u{2014}"); b.caret -= 1
            }
        }
        boxes[focus] = b
    }
    /// Our own keys arrive a little later, one by one, as in real life.
    func start() {
        send = { [unowned self] e in queue.append(e); DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { if !self.queue.isEmpty { self.route(self.queue.removeFirst()) } } }
    }
}

func runPretend() {
    let mac = PretendMac(); pretend = mac; mac.start(); axReady = [1, 2, 3]
    func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func press(_ c: CGKeyCode, _ s: String?, _ f: CGEventFlags = []) {
        for d in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: d)!; e.flags = f
            if let s { let u = Array(s.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
            if d { mac.route(e) }
        }
    }
    func go(_ s: String, _ gap: Double = 0.03) async { for c in s { c == " " ? press(49, " ") : press(0, String(c)); await nap(gap) } }
    func fresh(_ pid: pid_t, _ app: String, open: Bool = true, dash: Bool = false, text: String = "") {
        mac.boxes[pid] = .init(app: app, isOpen: open, text: text, caret: text.count, smartDash: dash); mac.focus = pid; reset(known: true)
    }
    var failed = 0
    func check(_ n: String, _ got: String, _ ok: (String) -> Bool) { if !ok(got) { failed += 1 }; print("\(ok(got) ? "PASS" : "FAIL")  \(n): \(got.replacingOccurrences(of: "\n", with: " / "))") }
    func saved() -> String { (try? String(contentsOf: wrongFile, encoding: .utf8)) ?? "" }
    Task { @MainActor in
        for (place, id) in [("notch", notchID), ("chat", claudeID)] {
            func t() -> String { mac.boxes[1]!.text }
            fresh(1, id); await go("make teh rigth side blue adn the lef one red"); await nap(2)
            check("\(place): fixed", t()) { $0.lowercased() == "make the right side blue and the left one red" }
            fresh(1, id); await go("ok can you mak eth e logo biger an dput it onthe left", 0.012); await nap(3.5)
            check("\(place): fast typing", t()) { $0.lowercased() == "ok can you make the logo bigger and put it on the left" }
            fresh(1, id); await go("so make teh lnik blue adn big"); await nap(1.8); press(6, "z", .maskCommand); await nap(0.3)
            check("\(place): Command-Z", t()) { $0 == "so make teh lnik blue adn big" }
            await go(" adn wide"); await nap(1.5); check("\(place): then left alone", t()) { $0 == "so make teh lnik blue adn big adn wide" }
            try? FileManager.default.removeItem(at: wrongFile)
            fresh(1, id); await go("make teh lnik blue now"); await nap(1.8); press(6, "z", .maskControl); await nap(0.3)
            check("\(place): Control-Z", t()) { $0 == "make teh lnik blue now" && saved().contains("make the link blue now") }
            fresh(1, id); await go("move teh box up"); press(36, "\r"); await nap(0.4); press(6, "z", .maskControl); await nap(0.2)
            check("\(place): Control-Z after Return", saved()) { $0.contains("move teh box up") && $0.contains("move the box up") }
            fresh(1, id); await go("ok teh tyoing"); press(36, "\r"); await go("call teh shop adn ask"); await nap(1.8)
            check("\(place): Return comes last", t()) { $0.lowercased() == "ok the typing\ncall the shop and ask" }
            fresh(1, id); await go("ok fix teh "); press(51, nil); await nap(0.2)
            check("\(place): delete", t()) { $0 == "ok fix the" }
            fresh(1, id); await go("so i want teh big one"); await nap(0.3); for _ in 0..<3 { press(123, nil) }; await go("very "); await nap(2)
            check("\(place): add in middle", t()) { $0.lowercased() == "so i want the big very one" }
            fresh(1, id, open: false); await go("teh weeknd adn frends "); await nap(1.8)
            check("\(place): box not allowed, left alone", t()) { $0 == "teh weeknd adn frends " }
            // The keyboard moves to another app while a fix is on its way.
            fresh(1, id); mac.boxes[2] = .init(app: "other", text: "keep all of this", caret: 16)
            await go("make teh box biger an dput it on teh left now", 0.012)
            let was = t(); for ms in 0..<250 { if injecting > 0 { break }; if ms == 249 { print("      (no fix was under way)") }; await nap(0.01) }
            mac.focus = 2; await nap(2)
            check("\(place): other app untouched", mac.boxes[2]!.text) { $0 == "keep all of this" }
            print("      typed box then reads: \(t())  (was: \(was))")
            mac.focus = 2; await go("teh adn ", 0.01); check("\(place): other apps never fixed", mac.boxes[2]!.text) { $0 == "keep all of thisteh adn " }
        }
        fresh(1, notchID, dash: true); await go("i dont want teh big one -- its fine adn good"); await nap(2)
        check("notch: after a long dash", mac.boxes[1]!.text) { $0.contains("the big one \u{2014}") && $0.hasSuffix("fine and good") }
        let shown = mac.boxes[1]!.text; press(6, "z", .maskCommand); await nap(0.3)
        check("notch: no blind undo after it", mac.boxes[1]!.text) { $0 == shown }
        fresh(1, notchID, text: "old note "); await go("teh new adn good part"); await nap(1.8)
        check("notch: adding to an old note", mac.boxes[1]!.text) { $0.lowercased() == "old note the new and good part" }
        check("which notch boxes", "\([isNotchBox("AXTextArea", nil), isNotchBox("AXTextField", "Ask Claude something"), isNotchBox("AXTextField", "Find a song to add"), isNotchBox("AXTextField", nil), isNotchBox("AXButton", nil)])") { $0 == "[true, true, false, false, false]" }
        let ui = App()      // the icon is hidden again before it can be drawn
        ui.hideIcon(); let hid = !ui.item.isVisible && settings.bool(forKey: "hideIcon")
        _ = ui.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false); let back = ui.item.isVisible && !settings.bool(forKey: "hideIcon")
        ui.hideIcon(); NSStatusBar.system.removeStatusItem(ui.item); settings.removePersistentDomain(forName: "local.chatfix.test")
        check("icon hides, and comes back on reopening", "\(hid) \(back)") { $0 == "true true" }
        check("keyboard never stuck", "\(injecting) \(held.count)") { $0 == "0 0" }
        print("failed: \(failed)"); exit(failed == 0 ? 0 : 1)
    }
}
#endif
