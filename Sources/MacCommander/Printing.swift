import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Drucken mit dem normalen macOS-Druckfenster. PDF, Bilder und Texte druckt MacCommander selbst,
/// alles andere (Pages, Word, Excel …) übernimmt das Standardprogramm der Datei.
@MainActor
enum Printing {
    struct Jobs {
        var operations: [NSPrintOperation] = []
        /// Dateien, die nur ihr eigenes Programm drucken kann
        var others: [URL] = []
    }

    static func jobs(for files: [URL], info: NSPrintInfo = .shared) -> Jobs {
        var jobs = Jobs()
        let images = PDFDocument()
        var imageNames: [String] = []
        for url in files {
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? .data
            if type.conforms(to: .pdf), let doc = PDFDocument(url: url), !doc.isLocked, doc.allowsPrinting,
               let op = doc.printOperation(for: copy(info), scalingMode: .pageScaleDownToFit, autoRotate: true) {
                op.jobTitle = url.lastPathComponent
                jobs.operations.append(op)
            } else if type.conforms(to: .image), let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
                images.insert(page, at: images.pageCount)
                imageNames.append(url.lastPathComponent)
            } else if type.conforms(to: .plainText) || type.conforms(to: .rtf), let op = textOperation(url, plain: !type.conforms(to: .rtf), info: copy(info)) {
                jobs.operations.append(op)
            } else {
                jobs.others.append(url)
            }
        }
        // Alle Bilder zusammen in ein Druckfenster, ein Bild pro Seite
        if images.pageCount > 0 {
            if let op = images.printOperation(for: copy(info), scalingMode: .pageScaleToFit, autoRotate: true) {
                op.jobTitle = imageNames.count == 1 ? imageNames[0] : "\(imageNames.count) Bilder"
                jobs.operations.append(op)
            }
        }
        return jobs
    }

    private static func copy(_ info: NSPrintInfo) -> NSPrintInfo { info.copy() as! NSPrintInfo }

    private static func textOperation(_ url: URL, plain: Bool, info: NSPrintInfo) -> NSPrintOperation? {
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: plain ? NSAttributedString.DocumentType.plain : .rtf]
        guard let read = try? NSAttributedString(url: url, options: options, documentAttributes: nil) else { return nil }
        let text = NSMutableAttributedString(attributedString: read)
        if plain {
            text.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.black],
                               range: NSRange(location: 0, length: text.length))
        }
        info.topMargin = 50; info.bottomMargin = 50; info.leftMargin = 50; info.rightMargin = 50
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let width = info.paperSize.width - 100
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.appearance = NSAppearance(named: .aqua)   // auch im Dunkelmodus schwarz auf weiß
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = url.lastPathComponent
        return op
    }
}
