import ServiceManagement
import SwiftUI

#if !KEYBOARD_TESTS
@main
#endif
@MainActor
struct CommonFind: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("CommonFind", systemImage: "magnifyingglass.circle") {
            SearchMenu(delegate: delegate, shortcut: delegate.shortcut)
        }
        Settings {
            ShortcutSettings(shortcut: delegate.shortcut)
                .environmentObject(delegate.login)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
    }
}

private struct SearchMenu: View {
    let delegate: AppDelegate
    @ObservedObject var shortcut: Shortcut

    var body: some View {
        Button("Search CommonFind") { delegate.showSearch() }
        Text(shortcut.error ?? "Global shortcut: \(shortcut.label)")
        Divider()
        SettingsLink { Text("Settings…") }.keyboardShortcut(",")
        Divider()
        Button("Quit CommonFind") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: Model

    override init() {
        model = Model()
        super.init()
    }

    #if KEYBOARD_TESTS
    init(model: Model) {
        self.model = model
        super.init()
    }
    #endif
    let login = LoginItem()
    lazy var shortcut = Shortcut()
    private var searchWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        shortcut.summon = { [weak self] in self?.toggleSearch() }
        model.refresh(force: false)
        // Only explicit installation requests opt in. Respect later changes in macOS.
        if CommandLine.arguments.contains("--enable-login") {
            login.setEnabled(true)
        }
        if CommandLine.arguments.contains("--enable-login") || CommandLine.arguments.contains("--login-status") {
            print("CommonFind login: \(login.description)")
            fflush(stdout)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSearch()
        return true
    }

    func toggleSearch() {
        if let window = searchWindow, window.isKeyWindow, window.isVisible, !window.isMiniaturized {
            window.performClose(nil)
        } else {
            showSearch()
        }
    }

    func showSearch() {
        model.showHome()
        if searchWindow == nil {
            let content = Explorer(model: model, shortcut: shortcut)
                .environmentObject(login)
                .frame(minWidth: 620, minHeight: 490)
            let window = LauncherWindow(contentViewController: NSHostingController(rootView: content))
            window.model = model
            model.dismissLauncher = { [weak window] in window?.close() }
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.backgroundColor = .clear
            window.isOpaque = false
            window.title = "CommonFind"
            window.setContentSize(NSSize(width: 740, height: 600))
            window.center()
            window.setFrameAutosaveName("CommonFind Launcher")
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.delegate = self
            searchWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        if searchWindow?.isMiniaturized == true { searchWindow?.deminiaturize(nil) }
        searchWindow?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .focusSearch, object: nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.dismissLauncher = nil
        model.previewVisible = false
        model.query = ""
        searchWindow = nil
    }
}

@MainActor
final class LoginItem: ObservableObject {
    private let service = SMAppService.mainApp
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var error: String?

    var description: String {
        if let error { return error }
        switch status {
        case .enabled: return "Enabled"
        case .requiresApproval: return "Allow CommonFind in System Settings → General → Login Items."
        case .notRegistered: return "Disabled"
        case .notFound: return "Install CommonFind.app in Applications first."
        @unknown default: return "Unknown login status"
        }
    }

    func refresh() {
        status = service.status
        error = nil
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        do {
            if enabled && status != .enabled && status != .requiresApproval {
                try service.register()
            } else if !enabled && (status == .enabled || status == .requiresApproval) {
                try service.unregister()
            }
        } catch {
            self.error = error.localizedDescription
        }
        status = service.status
    }
}

struct LoginSettings: View {
    @EnvironmentObject private var login: LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Launch CommonFind at login", isOn: Binding(
                get: { login.status == .enabled || login.status == .requiresApproval },
                set: { login.setEnabled($0) }))
            Text("Starts quietly in the menu bar. Closing search keeps the shortcut and indexing active.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if login.status == .requiresApproval || login.status == .notFound || login.error != nil {
                Text(login.description).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
    }
}
