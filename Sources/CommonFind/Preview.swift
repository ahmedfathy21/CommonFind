import Quartz
import SwiftUI
import SearchCore

struct PreviewPane: View {
    let item: Entry?
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Preview").font(.headline)
                Spacer()
                Button(action: close) { Label("Hide preview", systemImage: "xmark.circle.fill") }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Hide preview (⌘Y)")
            }.padding(12)
            Divider()
            if let item {
                if let url = item.url, item.kind == .file {
                    FilePreview(url: url)
                        .id(url)
                } else {
                    VStack(spacing: 12) {
                        if let url = item.url {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 72, height: 72)
                            Text(item.kind.rawValue).foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                Text(item.name).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.padding()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.url == nil ? "Clipboard" : item.name)
                        .fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                    Text(item.parent).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).help(item.parent)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            } else {
                Text("Select a result to preview it.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.background)
    }
}

private struct FilePreview: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var load: Task<Void, Never>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        // Avoid requesting previews for every intermediate row during key repeat.
        context.coordinator.load = Task { @MainActor [weak container] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let readable = await Task.detached { FileManager.default.isReadableFile(atPath: url.path) }.value
            guard !Task.isCancelled, let container else { return }
            if readable, let preview = QLPreviewView(frame: container.bounds, style: .compact) {
                preview.shouldCloseWithWindow = false
                preview.autostarts = false
                preview.autoresizingMask = [.width, .height]
                container.addSubview(preview)
                preview.previewItem = url as NSURL
            } else {
                let label = NSTextField(wrappingLabelWithString: "Preview unavailable. Check the file’s location and permissions.")
                label.alignment = .center
                label.textColor = .secondaryLabelColor
                label.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
                    label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14)
                ])
            }
        }
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.load?.cancel()
        for case let preview as QLPreviewView in view.subviews { preview.close() }
    }
}
