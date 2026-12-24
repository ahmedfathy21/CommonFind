import SwiftUI
import ImageIO

@MainActor
final class Wallpaper: ObservableObject {
    private let file = URL.applicationSupportDirectory.appending(path: "CommonFind/.appearance/background")
    @Published private(set) var image: NSImage?
    @Published private(set) var pinned = false
    @Published var error: String?
    private var source: URL?

    func refresh() {
        let custom = FileManager.default.fileExists(atPath: file.path)
        let url = custom ? file : NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        guard url != source || image == nil else { return }
        source = url
        pinned = custom
        image = url.flatMap { Self.load($0) }
    }

    private static func load(_ url: URL) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400
        ]
        guard let data = CGImageSourceCreateWithURL(url as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(data, 0, options as CFDictionary)
        else { return nil }
        return NSImage(cgImage: bitmap, size: .zero)
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use as Background"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let selected = Self.load(url) else {
            error = "Choose a readable image file."
            return
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: url).write(to: file, options: .atomic)
            source = file
            image = selected
            pinned = true
        } catch { self.error = error.localizedDescription }
    }

    func useDesktop() {
        do {
            if pinned { try FileManager.default.removeItem(at: file) }
            refresh()
        } catch { self.error = error.localizedDescription }
    }
}
