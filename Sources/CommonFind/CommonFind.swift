import Combine
import SwiftUI
import SearchCore

struct Explorer: View {
    @ObservedObject var model: Model
    @ObservedObject var shortcut: Shortcut
    @FocusState private var focused: Bool
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var landing: Bool { model.home && !model.searching }
    private let plum = Color(red: 0.25, green: 0.12, blue: 0.35)

    var body: some View {
        ZStack {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [plum.opacity(0.93), Color(red: 0.49, green: 0.17, blue: 0.39).opacity(0.92),
                    Color(red: 0.81, green: 0.32, blue: 0.24).opacity(0.94)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.purple.opacity(0.32), .clear], center: .leading, startRadius: 0, endRadius: 430)
            }.ignoresSafeArea()
            VStack(spacing: 0) {
                searchBar
                if landing && !model.previewVisible { shortcuts }
                sectionTitle
                GeometryReader { area in
                    HStack(spacing: 10) {
                        results.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if model.previewVisible {
                            PreviewPane(item: model.selected) {
                                model.previewVisible = false
                                focused = true
                            }.frame(width: area.size.width * 0.44)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                footer
            }
            .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 18)
        }
        .preferredColorScheme(.dark)
        .alert("Recording search", isPresented: Binding(get: { model.speechError != nil }, set: { if !$0 { model.speechError = nil } })) {
            Button("OK") { model.speechError = nil }
        } message: { Text(model.speechError ?? "") }
        .alert("Reset personalized ranking?", isPresented: $model.confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { model.resetUsage() }
        } message: {
            Text("Remove saved app and file usage. Your search index and files will stay intact.")
        }
        .alert("Personalized ranking", isPresented: Binding(get: { model.rankingError != nil }, set: { if !$0 { model.rankingError = nil } })) {
            Button("OK") { model.rankingError = nil }
        } message: { Text(model.rankingError ?? "") }
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in
            focused = true
        }
        .onReceive(timer) { _ in
            guard model.clipboard, model.searching, model.change != NSPasteboard.general.changeCount else { return }
            model.change = NSPasteboard.general.changeCount
            model.update(preserve: true)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 13) {
            Button { focused = true } label: { Image(systemName: "magnifyingglass").font(.title2.weight(.semibold)) }
                .keyboardShortcut("f").accessibilityLabel("Focus search")
            TextField("", text: $model.query, prompt: Text(model.searchContents ? "Search apps, files, or words inside them…" : "Search names and paths…").foregroundColor(plum.opacity(0.65)))
                .foregroundStyle(plum).textFieldStyle(.plain).font(.system(size: 18)).focused($focused)
                .onSubmit { model.activateSelection() }
                .accessibilityLabel("Search CommonFind")
            if !model.query.isEmpty {
                Button { model.query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Clear search")
            }
            Button { model.previewVisible.toggle(); focused = true } label: { Image(systemName: "sidebar.right") }
                .keyboardShortcut("y").help("Toggle preview (⌘Y)")
            Menu {
                Toggle("Learn from apps and files I open", isOn: $model.personalized)
                Button("Reset personalized ranking…") { model.confirmReset = true }
                Divider()
                Toggle("Search file contents", isOn: $model.searchContents)
                Button(model.speech ? "Disable spoken-word search" : "Enable on-device spoken-word search…") {
                    model.toggleSpeech()
                }.disabled(!model.searchContents)
                Toggle("Include current clipboard text", isOn: $model.clipboard)
                Divider()
                Button("All indexed items") { model.visit(nil) }
                Button("Applications") { model.visit(Model.apps[0]) }
                Button("System apps") { model.visit(Model.apps[1]) }
                ForEach(model.roots, id: \.self) { url in
                    Menu(url.path) {
                        Button("Browse") { model.visit(url) }
                        Button("Remove from search") { model.remove(url) }
                    }
                }
                Divider()
                Button("Refresh index") { model.refresh() }.keyboardShortcut("r")
                SettingsLink { Text("CommonFind settings…") }
            } label: { Image(systemName: "slider.horizontal.3") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Sources and search options")
        }
        .buttonStyle(.plain).font(.system(size: 16, weight: .medium)).foregroundStyle(plum)
        .environment(\.colorScheme, .light).tint(plum)
        .padding(.horizontal, 19).frame(height: 58)
        .background(Color.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 19))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }

    private var shortcuts: some View {
        let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            ?? URL(fileURLWithPath: "/Applications/Safari.app")
        let items = [("Files", URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")),
                     ("Browser", browser),
                     ("Calendar", URL(fileURLWithPath: "/System/Applications/Calendar.app")),
                     ("Terminal", URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")),
                     ("Settings", URL(fileURLWithPath: "/System/Applications/System Settings.app"))]
        return HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                Button {
                    if i == 0 { model.visit(nil) }
                    else { model.open(Entry(url: items[i].1, kind: .app)) }
                } label: {
                    VStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: items[i].1.path))
                            .resizable().frame(width: 60, height: 60).shadow(color: .black.opacity(0.2), radius: 4, y: 3)
                        Text(items[i].0).font(.system(size: 13, weight: .medium))
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(.vertical, 21).foregroundStyle(.white)
    }

    private var sectionTitle: some View {
        HStack(spacing: 10) {
            if !landing {
                Button { model.showHome(); focused = true } label: { Image(systemName: "house") }.help("Home")
                if let url = model.location, !model.searching, url.path != "/" {
                    Button { model.visit(url.deletingLastPathComponent()) } label: { Image(systemName: "arrow.up") }.help("Parent folder")
                }
            }
            Text(model.searching ? "Search results" : landing ? "Recent files" : model.location?.lastPathComponent ?? "All items")
                .font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Spacer()
            if landing {
                Button { model.visit(nil); focused = true } label: {
                    HStack { Text("View all"); Image(systemName: "arrow.right") }
                }
            } else {
                Text(model.searching && model.rows.count == 200 ? "Top 200" : "\(model.rows.count) items")
            }
        }.foregroundStyle(.white).buttonStyle(.plain)
            .padding(.horizontal, 9).padding(.top, landing && !model.previewVisible ? 2 : 19).padding(.bottom, 6)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button { model.add(); focused = true } label: {
                Label("Add folder", systemImage: "folder.badge.plus").fontWeight(.semibold)
            }.keyboardShortcut("o")
            Spacer()
            if model.reading || model.indexing || model.browsing {
                ProgressView().controlSize(.small)
            }
            Text("\(model.count) items" + (model.searchContents ? "  ·  \(model.textCount) with text" : "  ·  Names only"))
                .font(.callout.monospacedDigit()).lineLimit(1)
            if model.storageError != nil || model.limited || model.skipped + model.browseErrors > 0 || model.watchFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .help(model.storageError ?? (model.limited ? "Content index limited. Narrow your search folders." : "Some paths could not be read or watched."))
            }
            Divider().frame(height: 18)
            SettingsLink { Image(systemName: "gearshape") }.help("CommonFind settings · " + shortcut.label)
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .padding(.horizontal, 18).frame(height: 46)
        .background(LinearGradient(colors: [.purple.opacity(0.8), .pink.opacity(0.5), .orange.opacity(0.48)],
            startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.2)))
        .padding(.top, 10)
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
                if model.rows.isEmpty && !model.matching && !model.indexing && !model.browsing {
                    VStack(spacing: 9) {
                        Image(systemName: "folder.badge.plus").font(.largeTitle)
                        Text(model.searching ? (model.reading ? "Reading file contents…" : "No matches") : "No files here yet").font(.headline)
                        Text(landing ? "Add a folder to search its files and see recent changes." : "Try another search or add a folder.")
                            .font(.callout).multilineTextAlignment(.center)
                    }.foregroundStyle(.white.opacity(0.9))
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
                Text(item.excerpt ?? (landing ? (item.parent as NSString).lastPathComponent : item.parent)).font(.callout).foregroundStyle(.white.opacity(0.84))
                    .lineLimit(item.excerpt == nil ? 1 : 2).truncationMode(item.excerpt == nil ? .middle : .tail)
                    .help(item.parent)
            }
            Spacer()
            if !model.previewVisible {
                if item.excerpt != nil { Label("Contents", systemImage: "text.alignleft").font(.caption) }
                else if landing, let date = item.modified { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption) }
                else { Text(item.kind.rawValue).font(.callout) }
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 10).frame(height: item.excerpt == nil ? 54 : 70)
        .background(model.selection == item.id ? Color.white.opacity(0.23) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.selection == item.id ? .white.opacity(0.7) : .clear, lineWidth: 1.5))
        .accessibilityAddTraits(model.selection == item.id ? .isSelected : [])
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
                Button("Show in Finder") { model.reveal(url) }
            }
            Button(item.url == nil ? "Copy Text" : "Copy Path") { model.copy(item) }
        }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("CommonFind.focusSearch")
}
