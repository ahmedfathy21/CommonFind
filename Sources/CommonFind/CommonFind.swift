import Combine
import SwiftUI
import SearchCore

struct Explorer: View {
    @ObservedObject var model: Model
    @ObservedObject var shortcut: Shortcut
    @FocusState private var focused: Bool
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationSplitView {
            List {
                Section("Places") {
                    place("All items", "square.grid.2x2", nil)
                    ForEach(Model.apps, id: \.self) { url in
                        place(url.path.hasPrefix("/System") ? "System apps" : "Applications", "app.dashed", url)
                    }
                }
                Section("Search folders") {
                    ForEach(model.roots, id: \.self) { url in
                        place(url.lastPathComponent, "folder", url)
                            .contextMenu { Button("Remove from Search") { model.remove(url) } }
                    }
                    Button { model.add() } label: { Label("Add folder…", systemImage: "folder.badge.plus") }
                        .keyboardShortcut("o")
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 205)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    SettingsLink {
                        Label(shortcut.error == nil ? shortcut.label : "Check shortcut", systemImage: "keyboard")
                    }
                    .help("Change global shortcut")
                    Toggle("Clipboard text", isOn: $model.clipboard)
                        .toggleStyle(.switch).controlSize(.small)
                        .help("Include current text when searching. No history is kept.")
                }.padding()
            }
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search all items by name or path", text: $model.query)
                        .textFieldStyle(.plain).font(.title3).focused($focused)
                        .onSubmit { if let item = model.selected { model.open(item) } }
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 18)
                    Button {
                        model.previewVisible.toggle()
                        focused = true
                    } label: {
                        Label(model.previewVisible ? "Hide preview" : "Show preview", systemImage: "sidebar.right")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.previewVisible ? Color.accentColor : Color.secondary)
                    .keyboardShortcut("y", modifiers: .command)
                    .help("Toggle preview (⌘Y)")
                }
                .padding(11).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                .padding(14)
                Divider()
                GeometryReader { area in
                    HStack(spacing: 0) {
                        results.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if model.previewVisible {
                            Divider()
                            PreviewPane(item: model.selected) {
                                model.previewVisible = false
                                focused = true
                            }
                            .frame(width: area.size.width * 0.44)
                        }
                    }
                }
                Divider()
                HStack {
                    if model.indexing || model.browsing { ProgressView().controlSize(.small) }
                    Text(model.indexing ? "Indexing…" : "\(model.count) indexed")
                    if model.watchFailed { Text("Checking every 30s") }
                    if model.searching { Text("·  \(model.rows.count) shown (up to 200)") }
                    if model.skipped + model.browseErrors > 0 { Text("Some paths were inaccessible").foregroundStyle(.orange) }
                    Spacer()
                    Text("↑ ↓ Select    ↩ Open    ⌘F Search")
                }.font(.caption).foregroundStyle(.secondary).padding(10)
            }
            .navigationTitle(model.searching ? "Search results" : model.location?.lastPathComponent ?? "All items")
            .navigationSubtitle(model.searching ? "All locations" : model.location?.path ?? "Applications and added folders")
            .toolbar {
                Button { model.visit(model.location?.deletingLastPathComponent()) } label: {
                    Label("Parent folder", systemImage: "arrow.up")
                }.disabled(model.location == nil || model.location?.path == "/" || model.searching)
                Button { focused = true } label: { Label("Search", systemImage: "magnifyingglass") }.keyboardShortcut("f")
                Button { model.refresh() } label: { Label("Refresh index", systemImage: "arrow.clockwise") }.keyboardShortcut("r")
            }
        }
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in
            focused = true
        }
        .onExitCommand {
            if model.previewVisible { model.previewVisible = false; focused = true }
            else if model.query.isEmpty { NSApp.keyWindow?.performClose(nil) }
            else { model.query = ""; focused = true }
        }
        .onReceive(timer) { _ in
            guard model.clipboard, model.searching, model.change != NSPasteboard.general.changeCount else { return }
            model.change = NSPasteboard.general.changeCount
            model.update()
        }
    }

    func place(_ title: String, _ icon: String, _ url: URL?) -> some View {
        Button { model.visit(url); focused = true } label: {
            Label(title, systemImage: icon).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground((model.searching ? url == nil : model.location == url) ? Color.accentColor.opacity(0.18) : Color.clear)
        .help(url?.path ?? title)
    }

    func move(_ offset: Int) {
        let items = model.rows
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == model.selection } ?? 0
        model.selection = items[max(0, min(items.count - 1, current + offset))].id
    }

    var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { item in
                        row(item).id(item.id)
                    }
                }.padding(8)
            }
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .overlay {
                if model.rows.isEmpty && !model.indexing && !model.browsing {
                    ContentUnavailableView(model.searching ? "No matches" : "No items", systemImage: "folder",
                        description: Text(model.searching ? "Try fewer words or add a folder to search." : "Check folder access or refresh the index."))
                }
            }
        }
    }

    func row(_ item: Entry) -> some View {
        HStack(spacing: 12) {
            if let url = item.url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
            } else {
                Image(systemName: "doc.on.clipboard").font(.title2).frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).fontWeight(.medium).lineLimit(1)
                Text(item.parent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if !model.previewVisible { Text(item.kind.rawValue).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).frame(height: 52)
        .background(model.selection == item.id ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.open(item); focused = true }
        .onTapGesture { model.selection = item.id; focused = true }
        .contextMenu {
            Button("Preview") {
                model.selection = item.id
                model.previewVisible = true
                focused = true
            }
            if let url = item.url {
                Button("Open") { model.open(item) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button(item.url == nil ? "Copy Text" : "Copy Path") { model.copy(item) }
        }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("CommonFind.focusSearch")
}
