import AppKit
import Carbon.HIToolbox
import SearchCore

/// Send test events directly to the launcher. No global event posting or
/// Accessibility permission. Real app/file launches require --open.
@main @MainActor
struct Keyboard {
    static func wait(_ seconds: Double = 0.25) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    static func expect(_ label: String, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(6)
        while !condition() && Date() < deadline { wait(0.05) }
        guard condition() else {
            print("FAIL", label, "active", NSApp.isActive, "key window", NSApp.keyWindow as Any)
            exit(1)
        }
        print("PASS", label)
    }

    static func key(_ code: Int, _ string: String, modifiers: NSEvent.ModifierFlags = []) {
        if !(NSApp.keyWindow is LauncherWindow) { expect("launcher active") { NSApp.keyWindow is LauncherWindow } }
        let window = NSApp.keyWindow as! LauncherWindow
        var flags = modifiers
        if [kVK_UpArrow, kVK_DownArrow].contains(code) { flags.formUnion([.numericPad, .function]) }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: string, charactersIgnoringModifiers: string,
            isARepeat: false, keyCode: UInt16(code))!
        NSApp.sendEvent(event)
    }

    static func type(_ query: String) {
        let editor = NSApp.keyWindow!.firstResponder as! NSTextView
        editor.selectAll(nil)
        editor.insertText(query, replacementRange: editor.selectedRange())
    }

    static func main() throws {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
            MainActor.assumeIsolated {
                do { try runChecks(); exit(0) }
                catch { print(error); exit(1) }
            }
        }
        NSApp.run()
    }

    static func runChecks() throws {
        let fm = FileManager.default
        let root = ContentIndex.physical(fm.temporaryDirectory).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let docs = home.appendingPathComponent("Documents", isDirectory: true)
        let project = docs.appendingPathComponent("CFLocalProject", isDirectory: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        for name in ["Library", "node_modules", ".hidden"] {
            let skipped = home.appendingPathComponent(name)
            try fm.createDirectory(at: skipped, withIntermediateDirectories: true)
            try Data().write(to: skipped.appendingPathComponent("CFOmitted.txt"))
        }
        let keypad = CommandLine.arguments.contains("--folder-keypad")
        if keypad {
            for name in ["CFKeyFolder A", "CFKeyFolder B"] {
                try fm.createDirectory(at: docs.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }
        let model = Model(homeURL: home)
        let delegate = AppDelegate(model: model)
        let work = root.appendingPathComponent("CFChosenFolder", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        for n in 1...24 {
            try Data("CommonFind keyboard test \(n)".utf8).write(to: work.appendingPathComponent("CFKeyFixture \(n).txt"))
        }
        try fm.createDirectory(at: work.appendingPathComponent("CFTestFolder"), withIntermediateDirectories: true)
        try Data().write(to: work.appendingPathComponent("A Studio Reference.txt"))
        model.roots = []
        model.personalized = true
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        delegate.showSearch()
        expect("search field has focus") { NSApp.keyWindow?.firstResponder is NSTextView && !model.indexing }
        expect("Documents available without adding folders") { model.selected?.id == docs.path }
        if keypad {
            let launcher = NSApp.keyWindow!
            expect("folder catalog ready") { !model.discovering }
            type("CFKeyFolder")
            key(kVK_DownArrow, "\u{F701}")
            expect("arrow selects second folder") { model.selected?.name == "CFKeyFolder B" }
            key(kVK_ANSI_KeypadEnter, "\u{3}")
            expect("keypad Enter opens Finder and dismisses launcher") {
                !launcher.isVisible && model.location == nil &&
                    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            }
            return
        }
        type("Documents")
        if CommandLine.arguments.contains("--folder") {
            let launcher = NSApp.keyWindow!
            key(kVK_Return, "\r")
            expect("immediate Return opens Documents in Finder and dismisses launcher") {
                !launcher.isVisible && model.location == nil &&
                    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            }
            return
        }
        key(kVK_Return, "\r", modifiers: .option)
        expect("Option-Return browses Documents inside CommonFind") { model.location?.path == docs.path && model.rows.contains { $0.id == project.path } }
        type("CFLocalProject")
        expect("nested folder searchable") { model.selected?.id == project.path && !model.discovering }
        let note = project.appendingPathComponent("CFNewNote.txt")
        try Data("CFSecretBody".utf8).write(to: note)
        type("CFNewNote")
        expect("live home filename") { model.selected?.id == note.path }
        type("CFSecretBody")
        expect("automatic search skips file contents") { !model.matching && model.rows.isEmpty }
        type("CFNewNote")
        expect("filename still selected") { model.selected?.id == note.path }
        try fm.removeItem(at: note)
        expect("home deletion") { !model.matching && model.rows.isEmpty }
        type("CFOmitted")
        expect("home exclusions") { !model.matching && model.rows.isEmpty }
        model.showHome()
        model.roots = [work, project]
        model.refresh(force: false)
        expect("explicit roots ready") { !model.indexing && !model.discovering }
        type("CFLocalProject")
        expect("overlapping root appears once") { !model.matching && model.rows.filter { $0.id == project.path }.count == 1 }
        model.searchHome = false
        type("Documents")
        expect("turning off Home hides automatic places") { !model.matching && !model.rows.contains { $0.id == docs.path } }
        model.searchHome = true
        expect("turning on Home restores Documents") { !model.discovering && model.selected?.id == docs.path }
        type("CFChosenFolder")
        expect("chosen root searchable") { model.selected?.id == work.path }
        type("CFKeyFixture")
        expect("first result selected") { model.rows.count == 24 && model.selected?.name == "CFKeyFixture 1.txt" }
        for _ in 0..<18 { key(kVK_DownArrow, "\u{F701}") }
        key(kVK_UpArrow, "\u{F700}")
        expect("Down and Up while typing") { model.selected?.name == "CFKeyFixture 18.txt" && model.query == "CFKeyFixture" }
        wait()
        if CommandLine.arguments.contains("--snapshot"), let view = NSApp.keyWindow?.contentView,
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/keyboard.png"))
        }
        model.refresh()
        wait(0.45)
        expect("refresh preserves selection") { !model.matching && model.selected?.name == "CFKeyFixture 18.txt" }
        for _ in 0..<30 { key(kVK_UpArrow, "\u{F700}") }
        expect("selection stops at first row") { model.selected?.name == "CFKeyFixture 1.txt" }
        type("CFTestFolder")
        key(kVK_Return, "\r")
        type("CFNoMatchzzzz")
        wait()
        expect("edited query cancels queued Return") { model.rows.isEmpty && model.location == nil }
        key(kVK_Return, "\r")
        expect("no result stays open") { NSApp.keyWindow is LauncherWindow }
        type("CFTestFolder")
        key(kVK_ANSI_KeypadEnter, "\u{3}", modifiers: .option)
        expect("fast Option-keypad Enter browses folder") { model.location?.lastPathComponent == "CFTestFolder" }
        type("CFKeyFixture")
        key(kVK_DownArrow, "\u{F701}")
        expect("arrow during search") { model.selected?.name == "CFKeyFixture 2.txt" }
        model.previewVisible = true
        key(kVK_Escape, "\u{1b}")
        expect("Escape closes preview") { !model.previewVisible && model.searching }
        key(kVK_Escape, "\u{1b}")
        expect("Escape clears search") { model.query.isEmpty }
        let first = NSApp.keyWindow!
        delegate.shortcut.summon?()
        expect("shortcut hides launcher") { !first.isVisible }
        delegate.shortcut.summon?()
        expect("shortcut restores focus") { NSApp.keyWindow?.firstResponder is NSTextView }
        if CommandLine.arguments.contains("--open") {
            type("studio")
            let reference = "A Studio Reference.txt"
            let code = "Visual Studio Code"
            func precedes(_ a: String, _ b: String) -> Bool {
                guard !model.matching,
                      let first = model.rows.firstIndex(where: { $0.name == a }),
                      let second = model.rows.firstIndex(where: { $0.name == b }) else { return false }
                return first < second
            }
            expect("baseline alphabetical order for studio") { precedes(reference, code) }
            type("VS Code")
            let launcher = NSApp.keyWindow!
            key(kVK_Return, "\r")
            expect("immediate Return opens Visual Studio Code and closes launcher") {
                !launcher.isVisible && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.microsoft.VSCode"
            }
            model.query = "studio"
            expect("successful VS Code launch promotes it for studio") { precedes(code, reference) }
        }
        if CommandLine.arguments.contains("--file") {
            type("CFKeyFixture")
            expect("file results ready") { model.rows.count == 24 }
            key(kVK_DownArrow, "\u{F701}")
            key(kVK_DownArrow, "\u{F701}")
            key(kVK_UpArrow, "\u{F700}")
            let fileWindow = NSApp.keyWindow!
            let selected = model.selected!
            expect("second temporary file highlighted") { selected.name == "CFKeyFixture 2.txt" }
            let handler = NSWorkspace.shared.urlForApplication(toOpen: selected.url!)
            key(kVK_Return, "\r")
            expect("Return launches file handler and closes launcher") {
                !fileWindow.isVisible && NSWorkspace.shared.frontmostApplication?.bundleURL == handler
            }
            model.query = "CFKeyFixture"
            expect("successful file open promotes the second file") {
                !model.matching && model.selected?.id == selected.id
            }
            model.personalized = false
            expect("pausing personalization restores the standard order") {
                !model.matching && model.selected?.name == "CFKeyFixture 1.txt"
            }
            model.personalized = true
            expect("resuming personalization restores the learned order") {
                !model.matching && model.selected?.id == selected.id
            }
            model.resetUsage()
            expect("clearing history restores the standard order") {
                !model.matching && model.selected?.name == "CFKeyFixture 1.txt"
            }
        }
        if CommandLine.arguments.contains("--finder") {
            type("VS Code")
            expect("VS Code highlighted") { model.selected?.name == "Visual Studio Code" }
            let revealWindow = NSApp.keyWindow!
            key(kVK_Return, "\r", modifiers: .command)
            expect("Command-Return reveals in Finder") {
                !revealWindow.isVisible && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            }
        }
    }
}
