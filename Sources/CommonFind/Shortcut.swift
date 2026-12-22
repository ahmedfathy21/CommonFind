import Carbon.HIToolbox
import SwiftUI

@MainActor
final class Shortcut: ObservableObject {
    static let modifiers: [(String, Int)] = [
        ("⌃⌥", controlKey | optionKey), ("⌥⌘", optionKey | cmdKey),
        ("⇧⌘", shiftKey | cmdKey), ("⌃⌘", controlKey | cmdKey),
        ("⌃⇧", controlKey | shiftKey), ("⌥", optionKey), ("⌘", cmdKey), ("⌃", controlKey)
    ]
    static let keys = ["Space"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init)
    private static let codes = [kVK_Space, 0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,
                                29,18,19,20,21,23,22,26,28,25]
    @Published private(set) var modifier = 0
    @Published private(set) var key = 0
    @Published private(set) var error: String?
    private var binding: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var serial: UInt32 = 0
    var summon: (() -> Void)?
    var label: String { binding == nil ? "Off" : Self.modifiers[modifier].0 + Self.keys[key] }

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4346494E
            else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.summon?() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { error = "Could not start keyboard shortcuts."; return }
        let prefs = UserDefaults.standard
        if !prefs.bool(forKey: "shortcutOff") {
            apply(prefs.integer(forKey: "modifierIndex"), prefs.integer(forKey: "keyIndex"))
        }
    }

    func apply(_ m: Int, _ k: Int) {
        guard handler != nil, Self.modifiers.indices.contains(m), Self.keys.indices.contains(k) else { return }
        error = nil
        if binding != nil && modifier == m && key == k { return }
        serial &+= 1
        var next: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4346494E, id: serial)
        let result = RegisterEventHotKey(UInt32(Self.codes[k]), UInt32(Self.modifiers[m].1),
                                         id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &next)
        guard result == noErr, let next else {
            error = "Shortcut unavailable. Try another combination or free it in System Settings."
            return
        }
        if let binding { UnregisterEventHotKey(binding) }
        binding = next
        modifier = m
        key = k
        let prefs = UserDefaults.standard
        prefs.set(m, forKey: "modifierIndex")
        prefs.set(k, forKey: "keyIndex")
        prefs.set(false, forKey: "shortcutOff")
    }

    func disable() {
        if let binding { UnregisterEventHotKey(binding) }
        binding = nil
        error = nil
        UserDefaults.standard.set(true, forKey: "shortcutOff")
    }

    deinit {
        if let binding { UnregisterEventHotKey(binding) }
        if let handler { RemoveEventHandler(handler) }
    }
}

@MainActor
final class ShortcutDraft: ObservableObject {
    @Published var modifier = 0
    @Published var key = 0
}

struct ShortcutSettings: View {
    @ObservedObject var shortcut: Shortcut
    @StateObject private var draft = ShortcutDraft()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LoginSettings()
            Divider()
            Text("Global search shortcut").font(.headline)
            Text("Active shortcut: \(shortcut.label)")
            HStack {
                Picker("Modifiers", selection: $draft.modifier) {
                    ForEach(Shortcut.modifiers.indices, id: \.self) { Text(Shortcut.modifiers[$0].0) }
                }
                Picker("Key", selection: $draft.key) {
                    ForEach(Shortcut.keys.indices, id: \.self) { Text(Shortcut.keys[$0]) }
                }
            }
            Text("Keys use US keyboard positions. Choose a combination you don’t use in other apps.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = shortcut.error { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Disable") { shortcut.disable() }
                Spacer()
                Button("Use Default") { draft.modifier = 0; draft.key = 0; shortcut.apply(0, 0) }
                Button("Apply") { shortcut.apply(draft.modifier, draft.key) }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 410)
        .onAppear { draft.modifier = shortcut.modifier; draft.key = shortcut.key }
    }
}
