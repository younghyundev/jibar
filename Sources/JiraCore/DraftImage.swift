import Foundation

/// Where images go that are still being read: to the comment that was written when they were chosen.
public struct ImagePlace: Hashable, Sendable {
    let id = UUID()
}

/// A title that is being written, and the one it is to replace.
public struct TitleDraft: Equatable, Sendable {
    public let text: String
    public let was: String
    public init(text: String, was: String) { self.text = text; self.was = was }
}

/// An image that goes with a comment. It is uploaded only when the comment is sent.
public struct DraftImage: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let added = Date.now
    public let name: String
    /// "image/png" and the like.
    public let type: String
    public let data: Data
    public let width: Int
    public let height: Int
    /// The file in Jira, once it is there. Another try to send the comment takes it again.
    var attachment: String?
    /// The same file in the service that documents name files by.
    var media: String?
    /// A comment with it may have been saved, though Jira's answer never came. Then the file stays.
    var isDoubted = false

    /// What this app can show again.
    public static let sizeLimit = JiraClient.imageLimit
    public static let countLimit = 10

    public init(name: String, type: String, data: Data, width: Int, height: Int) {
        self.name = name; self.type = type; self.data = data; self.width = width; self.height = height
    }

    public static func == (one: DraftImage, other: DraftImage) -> Bool { one.id == other.id && one.attachment == other.attachment && one.media == other.media }

    var node: [String: Any]? {
        guard let media else { return nil }
        let attributes: [String: Any] = ["type": "file", "id": media, "collection": "", "alt": name, "width": width, "height": height]
        // Else it would be as wide as the comment, and a tall one longer than the window.
        let shown = max(1, min(width, 420, width * 480 / max(height, 1)))
        return ["type": "mediaSingle", "attrs": ["layout": "align-start", "width": shown, "widthType": "pixel"] as [String: Any], "content": [["type": "media", "attrs": attributes] as [String: Any]]]
    }

    /// The one part of a form, with the file.
    func form(boundary: String) -> Data {
        // A quote or a line break would end the name early.
        let name = String(name.map { $0.isNewline || $0 == "\"" || $0 == "\\" ? "_" : $0 })
        var form = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n".utf8)
        form.append(data)
        form.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return form
    }
}

extension Draft {
    /// With the images under the text. Nil when there is neither.
    func document(with images: [DraftImage]) -> [String: Any]? {
        let nodes = images.compactMap(\.node)
        guard !nodes.isEmpty else { return document }
        return ["type": "doc", "version": 1, "content": (document?["content"] as? [[String: Any]] ?? []) + nodes]
    }
}
