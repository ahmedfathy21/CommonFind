import Foundation
import AppKit
import AVFoundation
import PDFKit
import Vision

enum Extract {
    static let text: Set<String> = ["txt","md","markdown","csv","tsv","json","jsonl","log","html","htm","xml",
        "vcf","vcard","ics","eml","emlx","mbox","srt","vtt","swift","py","js","ts","css","yaml","yml","svg"]
    static let images: Set<String> = ["png","jpg","jpeg","heic","tif","tiff","webp","bmp"]
    static let media: Set<String> = ["mp3","m4a","aac","wav","flac","aiff","mp4","m4v","mov","mkv","webm"]
    static let office = ["docx": ["word/document.xml"], "xlsx": ["xl/sharedStrings.xml","xl/worksheets/sheet*.xml"],
                         "pptx": ["ppt/slides/slide*.xml"], "odt": ["content.xml"], "ods": ["content.xml"], "odp": ["content.xml"]]
    static let supported = text.union(images).union(media).union(office.keys).union(["rtf","pdf"])
    static let limit = 256 * 1024

    static func read(_ url: URL, speech: Bool) async -> String {
        let ext = url.pathExtension.lowercased()
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
            .ubiquitousItemDownloadingStatusKey, .fileSizeKey]),
            info.isRegularFile == true, info.isSymbolicLink != true,
            info.ubiquitousItemDownloadingStatus != .notDownloaded else { return "" }
        if media.contains(ext) {
            let asset = AVURLAsset(url: url, options: [AVURLAssetAllowsCellularAccessKey: false])
            var parts: [String] = []
            if let tags = try? await asset.load(.commonMetadata) {
                for tag in tags where tag.commonKey != .commonKeyArtwork {
                    if let value = try? await tag.load(.stringValue) { parts.append(value) }
                }
            }
            // Sample title cards and slides without playing the video.
            if ["mp4","mov","m4v"].contains(ext),
               let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0,
               let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty {
                let frames = AVAssetImageGenerator(asset: asset)
                frames.appliesPreferredTrackTransform = true
                frames.maximumSize = CGSize(width: 1280, height: 1280)
                for offset in [0.05, 0.5, 0.90] {
                    guard !Task.isCancelled else { break }
                    let time = CMTime(seconds: duration.seconds * offset, preferredTimescale: 600)
                    if let frame = try? await frames.image(at: time) { parts.append(recognize(frame.image)) }
                }
            }
            if speech, let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty {
                parts.append(await Recording.transcript(url))
            }
            return parts.joined(separator: " ")
        }
        return autoreleasepool {
            if text.contains(ext) {
                guard let data = prefix(url) else { return "" }
                let raw = decode(data)
                switch ext {
                case "eml", "emlx", "mbox": return mail(raw)
                case "html", "htm", "svg": return plain(raw)
                case "vcf", "vcard": return raw.replacingOccurrences(of: "\r\n ", with: "")
                default: return raw
                }
            }
            guard (info.fileSize ?? 0) <= 64 * 1024 * 1024 else { return "" }
            if let parts = office[ext] { return document(url, parts: parts) }
            if ext == "rtf", let data = prefix(url) {
                return NSAttributedString(rtf: data, documentAttributes: nil)?.string ?? ""
            }
            if ext == "pdf", let pdf = PDFDocument(url: url), !pdf.isLocked {
                var body = ""
                for n in 0..<min(pdf.pageCount, 150) {
                    if Task.isCancelled || body.utf8.count >= limit { break }
                    guard let page = pdf.page(at: n) else { continue }
                    if let value = page.string, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        body += value + "\n"
                    } else if n < 5 {
                        let thumb = page.thumbnail(of: NSSize(width: 1500, height: 1500), for: .mediaBox)
                        if let image = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            body += recognize(image) + "\n"
                        }
                    }
                }
                return body
            }
            if images.contains(ext), let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2000]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    return recognize(image)
                }
            }
            return ""
        }
    }

    private static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ") ?? ""
    }

    private static func prefix(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: limit)
    }

    private static func decode(_ data: Data) -> String {
        if data.starts(with: [255,254]) || data.starts(with: [254,255]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    // Read selected XML members into a bounded pipe. Never unpack the archive to disk.
    private static func document(_ url: URL, parts: [String]) -> String {
        let command = Process()
        let pipe = Pipe()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        command.arguments = ["-p", url.path] + parts
        command.standardOutput = pipe
        command.standardError = FileHandle.nullDevice
        command.standardInput = FileHandle.nullDevice
        do { try command.run() } catch { return "" }
        let handle = pipe.fileHandleForReading
        var data = Data()
        while !Task.isCancelled && data.count < 4 * limit {
            guard let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        try? handle.close()
        if command.isRunning { command.terminate() }
        command.waitUntilExit()
        return plain(decode(data))
    }

    static func plain(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
    }

    // Extract text MIME parts without opening attachments or loading remote HTML.
    private static func mail(_ raw: String, depth: Int = 0) -> String {
        guard depth < 6 else { return "" }
        let value = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard let split = value.range(of: "\n\n") else { return value }
        let headers = String(value[..<split.lowerBound])
        let lower = headers.lowercased()
        var body = String(value[split.upperBound...])
        if lower.contains("content-disposition: attachment") { return "" }
        if lower.contains("multipart/"), let start = headers.range(of: "boundary=", options: .caseInsensitive) {
            let boundary = headers[start.upperBound...].prefix { $0 != ";" && $0 != "\n" }
                .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !boundary.isEmpty {
                return headers + " " + body.components(separatedBy: "--" + boundary).dropFirst().prefix(40)
                    .map { mail($0.trimmingCharacters(in: .newlines), depth: depth + 1) }.joined(separator: " ")
            }
        }
        if lower.contains("content-type:") && !lower.contains("text/") { return headers }
        if lower.contains("encoding: base64"), let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) {
            body = decode(data)
        } else if lower.contains("quoted-printable") {
            let bytes = Array(body.replacingOccurrences(of: "=\n", with: "").utf8)
            var decoded = [UInt8]()
            var i = 0
            while i < bytes.count {
                if bytes[i] == 61, i + 2 < bytes.count,
                   let byte = UInt8(String(decoding: bytes[(i+1)...(i+2)], as: UTF8.self), radix: 16) {
                    decoded.append(byte); i += 3
                } else { decoded.append(bytes[i]); i += 1 }
            }
            body = String(decoding: decoded, as: UTF8.self)
        }
        return headers + " " + (lower.contains("text/html") ? plain(body) : body)
    }
}
