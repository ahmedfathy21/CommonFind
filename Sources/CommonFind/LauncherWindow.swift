import AppKit
import Carbon.HIToolbox

/// Route commands only in the launcher, before the field editor handles them.
final class LauncherWindow: NSWindow {
    weak var model: Model?

    private func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, attachedSheet == nil, let model,
              (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch Int(event.keyCode) {
        case kVK_UpArrow, kVK_DownArrow:
            guard flags.isEmpty else { return false }
            model.move(Int(event.keyCode) == kVK_UpArrow ? -1 : 1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            let action: Model.SelectionAction
            switch flags {
            case []: action = .open
            case .command: action = .reveal
            case .option: action = .browse
            default: return false
            }
            if !event.isARepeat { model.activateSelection(action) }
        case kVK_Escape:
            guard flags.isEmpty else { return false }
            if event.isARepeat { return true }
            if model.previewVisible { model.previewVisible = false }
            else if !model.query.isEmpty { model.query = "" }
            else { performClose(nil); return true }
            NotificationCenter.default.post(name: .focusSearch, object: nil)
        default: return false
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if !handle(event) { super.sendEvent(event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), handle(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
