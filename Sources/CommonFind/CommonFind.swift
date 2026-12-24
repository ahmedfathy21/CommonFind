import Combine
import SwiftUI
import SearchCore

struct Explorer: View {
    @ObservedObject var model: Model
    @ObservedObject var shortcut: Shortcut
    @FocusState private var focused: Bool
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var landing: Bool { model.home && !model.searching }
    @StateObject private var wallpaper = Wallpaper()
    private var overview: Bool { landing && !model.previewVisible }

    private var backdrop: some View {
        GeometryReader { area in
            if let image = wallpaper.image {
                Image(nsImage: image).resizable()
                    .aspectRatio(contentMode: wallpaper.pinned ? .fit : .fill)
                    .frame(width: area.size.width, height: area.size.height)
                    .clipped()
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.04)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: 12) {
            searchBar
                .frame(maxWidth: overview ? 540 : .infinity)
                .frame(maxHeight: overview ? .infinity : nil, alignment: .top)
                .background {
                    if overview && wallpaper.pinned {
                        backdrop.padding(.top, 10).padding(.bottom, -12)
                    }
                }
            VStack(spacing: 0) {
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
                Divider()
                footer
            }
            .frame(height: overview ? 210 : nil)
            .background(panel)
            if overview { shortcuts }
        }
        .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 14)
        .background {
            ZStack {
                Color.black
                if !overview || !wallpaper.pinned { backdrop }
            }.ignoresSafeArea()
        }
        .alert("Background", isPresented: Binding(get: { wallpaper.error != nil }, set: { if !$0 { wallpaper.error = nil } })) {
            Button("OK") { wallpaper.error = nil }
        } message: { Text(wallpaper.error ?? "") }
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
        .onAppear { wallpaper.refresh(); focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in
            wallpaper.refresh()
            focused = true
        }
        .onReceive(timer) { _ in
            guard model.clipboard, model.searching, model.change != NSPasteboard.general.changeCount else { return }
            model.change = NSPasteboard.general.changeCount
            model.update(preserve: true)
        }
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: 20).fill(Color(white: 0.105).opacity(0.9))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.14)))
    }

    private var searchBar: some View {
        HStack(spacing: 13) {
            Button { focused = true } label: { Image(systemName: "magnifyingglass").font(.title2.weight(.semibold)) }
                .keyboardShortcut("f").accessibilityLabel("Focus search")
            TextField("", text: $model.query, prompt: Text(model.searchContents ? "Search apps, files, or words inside them…" : "Search names and paths…").foregroundColor(Color.white.opacity(0.7)))
                .foregroundStyle(.white).textFieldStyle(.plain).font(.system(size: 18)).focused($focused)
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
                Toggle("Search names in Home", isOn: $model.searchHome)
                Toggle("Search file contents", isOn: $model.searchContents)
                Button(model.speech ? "Disable spoken-word search" : "Enable on-device spoken-word search…") {
                    model.toggleSpeech()
                }.disabled(!model.searchContents)
                Toggle("Include current clipboard text", isOn: $model.clipboard)
                Divider()
                Button("Browse Home") { model.visit(model.homeURL); focused = true }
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
        .buttonStyle(.plain).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
        .padding(.horizontal, 19).frame(height: 50)
        .background(Color(white: 0.13).opacity(0.96), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(focused ? 0.48 : 0.18), lineWidth: 1.5))
        .clipShape(Capsule())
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
                    if i == 0 { model.visit(model.homeURL); focused = true }
                    else { model.open(Entry(url: items[i].1, kind: .app)) }
                } label: {
                    VStack(spacing: 2) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: items[i].1.path))
                            .resizable().frame(width: 42, height: 42).shadow(color: .black.opacity(0.2), radius: 4, y: 3)
                        Text(items[i].0).font(.system(size: 11, weight: .medium))
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(9).frame(maxWidth: 440).foregroundStyle(.white).background(panel)
    }

    private var sectionTitle: some View {
        HStack(spacing: 10) {
            if !landing {
                Button { model.showHome(); focused = true } label: { Image(systemName: "house") }.help("Home")
                if let url = model.location, !model.searching, url.path != "/" {
                    Button { model.visit(url.deletingLastPathComponent()) } label: { Image(systemName: "arrow.up") }.help("Parent folder")
                }
            }
            Text(model.searching ? "Search results" : landing ? (model.showingPlaces ? "Folders" : "Recent files") : model.location?.lastPathComponent ?? "All items")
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
            .padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 6)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button { model.add(); focused = true } label: {
                Label("Add folder", systemImage: "folder.badge.plus").fontWeight(.semibold)
            }.keyboardShortcut("o")
            Spacer()
            if model.discovering || model.reading || model.indexing || model.browsing {
                ProgressView().controlSize(.small)
            }
            Text("\(model.count) items" + (model.searchContents ? "  ·  \(model.textCount) with text" : "  ·  Names only"))
                .font(.callout.monospacedDigit()).lineLimit(1)
            if model.homeLimited || model.storageError != nil || model.limited || model.skipped + model.browseErrors > 0 || model.watchFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .help(model.storageError ?? (model.homeLimited ? "Some home folders could not be read or watched. Check Files and Folders permissions, then refresh." : model.limited ? "Content index limited. Narrow your search folders." : "Some paths could not be read or watched."))
            }
            Divider().frame(height: 18)
            Menu {
                Button("Choose background image…") { wallpaper.choose(); focused = true }
                Button("Use Mac wallpaper") { wallpaper.useDesktop(); focused = true }
                    .disabled(!wallpaper.pinned)
            } label: { Image(systemName: "photo") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Change background").accessibilityLabel("Change background")
            SettingsLink { Image(systemName: "gearshape") }.help("CommonFind settings · " + shortcut.label)
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .padding(.horizontal, 18).frame(height: 46)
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
                if model.rows.isEmpty && !model.matching && !model.indexing && !model.browsing && !model.discovering {
                    VStack(spacing: 9) {
                        Image(systemName: "folder.badge.plus").font(.largeTitle)
                        Text(model.browseErrors > 0 ? "Folder unavailable" : model.searching ? (model.reading ? "Reading file contents…" : "No matches") : "No files here yet").font(.headline)
                        Text(model.browseErrors > 0 ? "Check access in System Settings under Privacy & Security, Files and Folders." : landing ? "Add a folder to search its files and see recent changes." : "Try another search or add a folder.")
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
                if item.kind == .folder {
                    Button("Open in Finder") {
                        if NSWorkspace.shared.open(url) { model.dismissLauncher?() }
                    }
                }
                Button("Show in Finder") { model.reveal(url) }
            }
            Button(item.url == nil ? "Copy Text" : "Copy Path") { model.copy(item) }
        }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("CommonFind.focusSearch")
}
