import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Turns a `ShareReport` into a PNG (saved or copied) or a CSV file.
@MainActor
enum ShareExporter {
    enum Format {
        case image, csv

        var type: UTType { self == .image ? .png : .commaSeparatedText }
    }

    /// The share card as PNG data at 2x.
    static func png(_ report: ShareReport) -> Data? {
        let renderer = ImageRenderer(content: ShareCard(report: report))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Asks where to save (Downloads by default) and writes the file. Returns the saved URL, or nil if cancelled.
    static func save(_ report: ShareReport, as format: Format) throws -> URL? {
        let data: Data
        switch format {
        case .image:
            guard let png = png(report) else { throw ExportError.render }
            data = png
        case .csv:
            data = Data(report.csv.utf8)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = report.fileName
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Puts the image on the clipboard for pasting into Slack, email or a doc.
    static func copy(_ report: ShareReport) throws {
        guard let png = png(report) else { throw ExportError.render }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        if let image = NSImage(data: png) { pasteboard.writeObjects([image]) }
    }

    enum ExportError: LocalizedError {
        case render
        var errorDescription: String? { "Couldn't draw the image." }
    }
}
