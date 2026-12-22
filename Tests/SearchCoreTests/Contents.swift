import Foundation
import SearchCore

extension SearchTests {
    static func testContents() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: root.appendingPathComponent(name))
        }
        try write("schedule.md", "Deliver the Café invitations by Friday")
        try write("people.vcf", "BEGIN:VCARD\nFN:Jordan Example\nEND:VCARD")
        try write("conversation.json", "{\"text\":\"lunch downtown\"}")
        try write("note.eml", "Content-Type: text/plain\r\nContent-Transfer-Encoding: base64\r\n\r\n" + Data("Tangerine sunset".utf8).base64EncodedString())
        try write("meeting.vtt", "WEBVTT\n00:01 --> 00:02\nResearch milestone")
        try write("meeting.mp4", "")
        let store = ContentIndex()
        let data = Scan.read([root]).entries
        await store.rebuild(data) { _,_ in }
        for (query, file) in [("cafe fri","schedule.md"),("Jordan","people.vcf"),("downtown","conversation.json"),("tangerine","note.eml"),("milestone","meeting.mp4")] {
            let hits = Search.matches(query, in: data, content: await store.hits(query))
            checkEqual(hits.first(where: { $0.name == file })?.excerpt != nil, true)
        }
        try write("schedule.md", "Updated location")
        try fm.removeItem(at: root.appendingPathComponent("people.vcf"))
        await store.rebuild(Scan.read([root]).entries) { _,_ in }
        checkEqual(await store.hits("Friday"), [:])
        checkEqual(await store.hits("Jordan"), [:])
        checkEqual(await store.hits("updated").count, 1)
        print("Passed text, contacts, email, chat, captions, edits and removal.")
    }
}

import AppKit
import PDFKit

extension SearchTests {
    @MainActor static func testDocuments() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("word"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sample = NSAttributedString(string: "Orchard Sunrise", attributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
        let image = NSImage(size: NSSize(width: 800, height: 240))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        sample.draw(at: NSPoint(x: 42, y: 80))
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("image.png"))
        let pdf = PDFDocument()
        pdf.insert(PDFPage(image: image)!, at: 0)
        precondition(pdf.write(to: root.appendingPathComponent("scan.pdf")))
        try Data("<w:document><w:t>Orchard Sunrise</w:t></w:document>".utf8).write(to: root.appendingPathComponent("word/document.xml"))
        let zip = Process()
        zip.currentDirectoryURL = root
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q","letter.docx","word/document.xml"]
        try zip.run()
        zip.waitUntilExit()
        let store = ContentIndex()
        await store.rebuild(Scan.read([root], recursive: false).entries) { _,_ in }
        let hits = await store.hits("Orchard")
        checkEqual(Set(hits.keys.map { URL(fileURLWithPath: $0).lastPathComponent }), ["image.png","scan.pdf","letter.docx"])
        print("Passed image OCR, scanned PDF and DOCX tests.")
    }
}
