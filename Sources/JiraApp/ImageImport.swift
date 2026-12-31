import AppKit
import ImageIO
import JiraCore
import UniformTypeIdentifiers

/// Images from the pasteboard or a drag, as what Jira and this app can both show.
enum ImageImport {
    enum Source: Sendable {
        case file(URL)
        case data(Data)
    }

    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    /// Whether there are images and nothing else: tables and formatted texts bring a picture of themselves along, which nobody wants. The images themselves aren't read for this.
    static func isOffered(on board: NSPasteboard) -> Bool {
        let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", files = files(on: board)
        if !files.isEmpty {
            // The Finder gives the names with the files.
            let names = Set(files.flatMap { [$0.path(percentEncoded: false), $0.absoluteString, $0.lastPathComponent, $0.deletingPathExtension().lastPathComponent] })
            return files.allSatisfy { type(of: $0)?.conforms(to: .image) == true } && text.split(whereSeparator: \.isNewline).allSatisfy { names.contains(String($0)) }
        }
        guard board.availableType(from: [.png, .tiff]) != nil else { return false }
        // A browser gives the image's address with it.
        guard !text.isEmpty else { return true }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), url.scheme?.hasPrefix("http") == true else { return false }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true || board.string(forType: .html)?.contains("<img") == true
    }

    static func sources(on board: NSPasteboard) -> [Source]? {
        guard isOffered(on: board) else { return nil }
        let files = files(on: board)
        return files.isEmpty ? (board.data(forType: .png) ?? board.data(forType: .tiff)).map { [.data($0)] } : files.map(Source.file)
    }

    private static func files(on board: NSPasteboard) -> [URL] { board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    private static func type(of file: URL) -> UTType? { try? file.resourceValues(forKeys: [.contentTypeKey]).contentType }

    struct Refusal: Error { let reason: String }

    /// Takes a while for a large one, so not on the main thread.
    static func image(_ source: Source, at time: Date, number: Int) throws(Refusal) -> DraftImage {
        let unreadable = Refusal(reason: localized("이미지를 읽을 수 없습니다.")), tooLarge = Refusal(reason: localized("이미지가 너무 큽니다. 20MB까지 넣을 수 있습니다."))
        let data: Data, name: String?
        switch source {
        case .file(let url):
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw unreadable }
            // What is converted may still get small enough, but nobody waits for reading any size.
            guard size <= 5 * DraftImage.sizeLimit else { throw tooLarge }
            guard let read = try? Data(contentsOf: url) else { throw unreadable }
            (data, name) = (read, url.deletingPathExtension().lastPathComponent)
        case .data(let read): (data, name) = (read, nil)
        }
        guard let reader = CGImageSourceCreateWithData(data as CFData, nil), let kind = CGImageSourceGetType(reader).flatMap({ UTType($0 as String) }),
              let facts = CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { throw unreadable }
        // Turned by the camera, it is shown the other way round.
        let isTurned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let isKept = [UTType.png, .jpeg, .gif, .webP].contains(kind), type = isKept ? kind : kind.conforms(to: .heic) || kind.conforms(to: .heif) ? .jpeg : .png
        // Taken apart it needs four bytes for each dot, however small the file is.
        guard isKept || width * height <= 100_000_000 else { throw tooLarge }
        let result = isKept ? data : try converted(reader, to: type, unreadable)
        guard result.count <= DraftImage.sizeLimit else { throw tooLarge }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let title = name ?? "image-\(formatter.string(from: time))" + (number > 0 ? "-\(number + 1)" : "")
        return DraftImage(name: "\(title).\(type.preferredFilenameExtension ?? "png")", type: type.preferredMIMEType ?? "image/png", data: result,
                          width: isTurned ? height : width, height: isTurned ? width : height)
    }

    private static func converted(_ reader: CGImageSource, to type: UTType, _ refusal: Refusal) throws(Refusal) -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw refusal }
        CGImageDestinationAddImageFromSource(writer, reader, 0, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw refusal }
        return data as Data
    }

    /// A small picture for the comment field.
    static func thumbnail(_ image: DraftImage, side: CGFloat) -> CGImage? {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateWithData(image.data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, how as CFDictionary) }
    }
}
