import AppKit
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Local file conversions. Sources are only read; every result gets a new name.
enum FileActions {
    struct Output {
        var files: [URL]
        var note: String
        var clipboardText: String?
    }

    static func perform(_ action: FileAction, on urls: [URL], outputFolder: URL?,
                        completion: @escaping (Result<Output, Error>) -> Void) {
        let work = { Result { try run(action, urls, outputFolder) } }
        // Laying out documents uses AppKit and must happen on the main thread.
        // (Office files are handed to Apple's apps, which can take a while, so they stay off it.)
        if urls.contains(where: { FileKind.of($0) == .document }), !urls.contains(where: { FileKind.of($0) == .office }), action == .toPDF || action == .extractText {
            DispatchQueue.main.async { completion(work()) }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = work()
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    private static func fail(_ text: String) -> DocumentIO.Failure { DocumentIO.Failure(text) }

    private static func destination(_ source: URL, _ folder: URL?, suffix: String = "", ext: String) -> URL {
        OutputName.unique(source.deletingPathExtension().lastPathComponent + suffix, ext: ext,
                          in: folder ?? source.deletingLastPathComponent())
    }

    static func run(_ action: FileAction, _ urls: [URL], _ folder: URL?) throws -> Output {
        var files: [URL] = []
        var note = "Saved"
        switch action {
        case .airdrop, .hold:
            break
        case .zip:
            files = [try zip(urls, folder)]
        case .unzip:
            for url in urls {
                let target = destination(url, folder, ext: "")
                try tool("/usr/bin/ditto", ["-x", "-k", url.path, target.path])
                files.append(target)
            }
            note = "Unzipped"
        case .toPDF:
            for url in urls {
                let target = destination(url, folder, ext: "pdf")
                if FileKind.of(url) == .image {
                    try pdf(from: [url]).writeOrThrow(to: target)
                } else if FileKind.of(url) == .office {
                    try officePDF(url, to: target)
                } else {
                    try documentPDF(url, to: target)
                }
                files.append(target)
            }
        case .combinePDF:
            let target = destination(urls[0], folder, suffix: " combined", ext: "pdf")
            try pdf(from: urls).writeOrThrow(to: target)
            files = [target]
        case .toPNG, .toJPEG, .toHEIC:
            let type: UTType = action == .toPNG ? .png : action == .toJPEG ? .jpeg : .heic
            let ext = action == .toPNG ? "png" : action == .toJPEG ? "jpg" : "heic"
            for url in urls {
                let target = destination(url, folder, ext: ext)
                try write(load(url), as: type, quality: 0.92, to: target)
                files.append(target)
            }
        case .halve:
            for url in urls {
                let image = try load(url, scale: 0.5)
                let png = url.pathExtension.lowercased() == "png"
                let target = destination(url, folder, suffix: " half", ext: png ? "png" : "jpg")
                try write(image, as: png ? .png : .jpeg, quality: 0.9, to: target)
                files.append(target)
            }
        case .compress:
            var saved = 0
            for url in urls {
                let target: URL
                if FileKind.of(url) == .pdf {
                    let document = try open(url)
                    target = destination(url, folder, suffix: " compressed", ext: "pdf")
                    let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true,
                                                                  .optimizeImagesForScreenOption: true]
                    guard document.write(to: target, withOptions: options) else { throw fail("The PDF could not be written.") }
                } else {
                    let image = try load(url)
                    let alpha = hasAlpha(image)
                    target = destination(url, folder, suffix: " compressed", ext: alpha ? "heic" : "jpg")
                    try write(image, as: alpha ? .heic : .jpeg, quality: 0.6, to: target)
                }
                if size(target) >= size(url) {
                    try? FileManager.default.removeItem(at: target)
                } else {
                    files.append(target)
                    saved += size(url) - size(target)
                }
            }
            if files.isEmpty { throw fail("Already compact: compressing would not make it smaller.") }
            note = "Saved \(ByteCountFormatter.string(fromByteCount: Int64(saved), countStyle: .file)) of space"
        case .removeBackground:
            for url in urls {
                let target = destination(url, folder, suffix: " no background", ext: "png")
                try write(cutOut(load(url)), as: .png, quality: 1, to: target)
                files.append(target)
            }
        case .extractText:
            var texts: [String] = []
            for url in urls {
                let text = try text(from: url)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let target = destination(url, folder, suffix: " text", ext: "txt")
                try text.write(to: target, atomically: true, encoding: .utf8)
                files.append(target)
                texts.append(text)
            }
            if texts.isEmpty { throw fail("No text was found.") }
            return Output(files: files, note: "Text copied to the clipboard", clipboardText: texts.joined(separator: "\n\n"))
        case .pdfToImages, .splitPDF:
            for url in urls {
                let document = try open(url)
                guard document.pageCount <= 500 else { throw fail("More than 500 pages is too many for this.") }
                let target = destination(url, folder, suffix: action == .splitPDF ? " split" : " pages", ext: "")
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                for i in 0..<document.pageCount {
                    guard let page = document.page(at: i) else { continue }
                    let name = String(format: "page %03d", i + 1)
                    if action == .splitPDF {
                        let single = PDFDocument()
                        single.insert(page.copy() as! PDFPage, at: 0)
                        try single.writeOrThrow(to: target.appendingPathComponent(name + ".pdf"))
                    } else {
                        try write(render(page), as: .png, quality: 1, to: target.appendingPathComponent(name + ".png"))
                    }
                }
                files.append(target)
            }
        }
        return Output(files: files, note: note)
    }

    // MARK: Images

    /// Loads with the camera orientation applied.
    private static func load(_ url: URL, scale: Double = 1) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw fail("\(url.lastPathComponent) is not a readable image.")
        }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(1, Int(Double(max(width, height)) * scale))] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw fail("\(url.lastPathComponent) could not be decoded.")
        }
        return image
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    private static func write(_ image: CGImage, as type: UTType, quality: Double, to url: URL) throws {
        // JPEG has no transparency; put it on white rather than black.
        let image = type == .jpeg ? flattened(image) : image
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw fail("This Mac cannot write \(type.preferredFilenameExtension ?? "that") images.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw fail("\(url.lastPathComponent) could not be written.") }
    }

    private static func flattened(_ image: CGImage) -> CGImage {
        guard hasAlpha(image),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    private static func cutOut(_ image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw fail("No clear subject was found to cut out.")
        }
        let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances,
                                                         from: handler, croppedToInstancesExtent: false)
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let result = CIContext().createCGImage(ci, from: ci.extent) else { throw fail("The cut-out failed.") }
        return result
    }

    // MARK: PDF and text

    private static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw fail("\(url.lastPathComponent) is not a readable PDF.") }
        guard !document.isLocked else { throw fail("\(url.lastPathComponent) is password protected.") }
        return document
    }

    private static func pdf(from urls: [URL]) throws -> PDFDocument {
        let result = PDFDocument()
        for url in urls {
            if FileKind.of(url) == .pdf {
                let source = try open(url)
                for i in 0..<source.pageCount {
                    if let page = source.page(at: i)?.copy() as? PDFPage { result.insert(page, at: result.pageCount) }
                }
            } else {
                let image = try load(url)
                let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                guard let page = PDFPage(image: picture) else { throw fail("\(url.lastPathComponent) could not be added.") }
                result.insert(page, at: result.pageCount)
            }
        }
        return result
    }

    private static func render(_ page: PDFPage) throws -> CGImage {
        let bounds = page.bounds(for: .mediaBox)
        let turned = page.rotation % 180 != 0
        let size = CGSize(width: turned ? bounds.height : bounds.width, height: turned ? bounds.width : bounds.height)
        let scale = min(2, 6000 / max(size.width, size.height))
        let thumbnail = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw fail("A page could not be drawn.")
        }
        return image
    }

    private static func recognise(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        // Dark text on a transparent background would otherwise be read as black on black.
        try VNImageRequestHandler(cgImage: flattened(image)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func text(from url: URL) throws -> String {
        switch FileKind.of(url) {
        case .image: return try recognise(load(url))
        case .pdf:
            let document = try open(url)
            return try (0..<min(document.pageCount, 100)).map { i in
                guard let page = document.page(at: i) else { return "" }
                let text = page.string ?? ""
                // Scanned pages have no text layer, so read the picture.
                return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? try recognise(render(page)) : text
            }.joined(separator: "\n\n")
        default:
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        }
    }

    /// Paginates a text document to PDF. Simple layouts survive; complex ones may change.
    private static func documentPDF(_ url: URL, to target: URL) throws {
        let content: NSAttributedString
        if ["txt", "md"].contains(url.pathExtension.lowercased()) {
            content = NSAttributedString(string: try String(contentsOf: url, encoding: .utf8),
                                         attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
        } else {
            content = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        }
        guard content.length > 0 else { throw fail("\(url.lastPathComponent) has no text.") }
        let info = NSPrintInfo()
        info.paperSize = NSPrintInfo.shared.paperSize
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = target
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: info.paperSize.width - 108, height: 10))
        view.appearance = NSAppearance(named: .aqua)
        view.backgroundColor = .white
        view.textStorage?.setAttributedString(content)
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run(), FileManager.default.fileExists(atPath: target.path) else {
            throw fail("\(url.lastPathComponent) could not be converted.")
        }
    }

    // MARK: Office and iWork

    static func officeApp(for url: URL) -> (name: String, id: String) {
        switch url.pathExtension.lowercased() {
        case "key", "ppt", "pptx": return ("Keynote", "com.apple.Keynote")
        case "numbers", "xls", "xlsx", "csv": return ("Numbers", "com.apple.Numbers")
        default: return ("Pages", "com.apple.Pages")
        }
    }

    /// Asks Pages, Keynote or Numbers to export. Paths are passed as arguments, never pasted into the script.
    private static func officePDF(_ url: URL, to target: URL) throws {
        let app = officeApp(for: url)
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) != nil else {
            throw fail("\(app.name) is needed to convert this file and is not installed.")
        }
        let script = """
        on run argv
            set source to POSIX file (item 1 of argv)
            set output to POSIX file (item 2 of argv)
            with timeout of 120 seconds
                tell application id "\(app.id)"
                    set doc to open source
                    export doc to output as PDF
                    close doc saving no
                end tell
            end timeout
        end run
        """
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, url.path, target.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if message.contains("-1743") {
            throw fail("Allow NotchFlow to control \(app.name) under Privacy & Security → Automation.")
        }
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: target.path) else {
            throw fail("\(app.name) could not convert \(url.lastPathComponent).")
        }
    }

    // MARK: Archives

    private static func zip(_ urls: [URL], _ folder: URL?) throws -> URL {
        let parent = folder ?? urls[0].deletingLastPathComponent()
        let manager = FileManager.default
        if urls.count == 1 {
            let target = destination(urls[0], folder, ext: "zip")
            try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", urls[0].path, target.path])
            return target
        }
        let staging = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        for url in urls {
            let name = OutputName.unique(url.deletingPathExtension().lastPathComponent, ext: url.pathExtension, in: staging)
            try manager.copyItem(at: url, to: name)
        }
        let target = OutputName.unique("Archive", ext: "zip", in: parent)
        try tool("/usr/bin/ditto", ["-c", "-k", staging.path, target.path])
        return target
    }

    private static func tool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw fail("The archive operation failed.") }
    }

    private static func size(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    }
}

private extension PDFDocument {
    func writeOrThrow(to url: URL) throws {
        guard pageCount > 0, write(to: url) else { throw DocumentIO.Failure("\(url.lastPathComponent) could not be written.") }
    }
}
