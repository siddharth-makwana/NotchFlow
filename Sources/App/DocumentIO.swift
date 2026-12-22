import AppKit
import PDFKit
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case txt, md, docx
    var id: String { rawValue }
    var title: String {
        switch self {
        case .txt: return "Plain Text"
        case .md: return "Markdown"
        case .docx: return "Word Document"
        }
    }
    var type: UTType {
        switch self {
        case .txt: return .plainText
        case .md: return UTType(filenameExtension: "md") ?? .plainText
        case .docx: return UTType(filenameExtension: "docx") ?? .data
        }
    }
}

enum DocumentIO {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let importTypes: [UTType] = [.plainText, .pdf,
                                        UTType(filenameExtension: "md") ?? .plainText,
                                        UTType(filenameExtension: "docx") ?? .data]

    static func read(_ url: URL) throws -> String {
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard size <= 30_000_000 else { throw Failure("The file is larger than 30 MB.") }
        let text: String
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { throw Failure("This PDF could not be opened.") }
            guard !pdf.isLocked else { throw Failure("This PDF is password protected.") }
            text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n\n")
        case "docx":
            text = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                          documentAttributes: nil).string
        default:
            var encoding = String.Encoding.utf8
            if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
                text = utf8
            } else {
                text = try String(contentsOf: url, usedEncoding: &encoding)
            }
        }
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let isMarkdown = ["md", "markdown"].contains(url.pathExtension.lowercased())
        let result = isMarkdown ? MarkdownStripper.plainText(normalised) : normalised
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure("No text was found. Scanned PDFs contain only images.")
        }
        return result
    }

    static func write(_ text: String, to url: URL, format: ExportFormat) throws {
        if format == .docx {
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13)])
            let data = try string.data(from: NSRange(location: 0, length: string.length),
                                       documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            try data.write(to: url, options: .atomic)
        } else {
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
