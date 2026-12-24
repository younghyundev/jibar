import JiraCore
import SwiftUI

/// Pictures once fetched stay until the app quits.
@MainActor
final class AvatarStore {
    struct Picture: Sendable { let data: Data; let type: String; let image: CGImage }
    static let shared = AvatarStore(CommandLine.arguments.contains("--demo") ? DemoTransport() : NetworkTransport(mayRedirect: AvatarURL.mayRedirect))
    private static let sizeLimit = 1_000_000, countLimit = 500

    private let transport: Transport
    private var pictures: [URL: Picture] = [:]
    private var loading: [URL: Task<Picture?, Never>] = [:]

    init(_ transport: Transport) { self.transport = transport }

    func known(_ url: URL) -> Picture? { pictures[url] }

    /// Nil when it can't be had; asking again tries again.
    func picture(_ url: URL) async -> Picture? {
        if let picture = pictures[url] { return picture }
        let task = loading[url] ?? Task { [transport] in
            var request = URLRequest(url: url)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await transport.image(request, limit: Self.sizeLimit),
                  response.statusCode == 200, let image = NSBitmapImageRep(data: data)?.cgImage else { return nil }
            return Picture(data: data, type: response.mimeType ?? "image/png", image: image)
        }
        loading[url] = task
        let picture = await task.value
        loading[url] = nil
        if let picture {
            if pictures.count >= Self.countLimit { pictures.remove(at: pictures.startIndex) }
            pictures[url] = picture
        }
        return picture
    }
}

/// Stands left of a name; its first letter until there is a picture.
struct Avatar: View {
    @AppStorage(Zoom.key) private var zoom = 1.0
    let name: String
    let url: URL?
    var size: CGFloat = 18
    @State private var loaded: (url: URL, image: CGImage)?

    private var image: CGImage? {
        guard let url else { return nil }
        return loaded?.url == url ? loaded?.image : AvatarStore.shared.known(url)?.image
    }

    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill() } else {
                Text(name.prefix(1)).font(.system(size: size * zoom * 0.5, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size * zoom, height: size * zoom).clipShape(.circle)
        .alignmentGuide(.firstTextBaseline) { [zoom] in $0[VerticalAlignment.center] + 4 * zoom }
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url, let picture = await AvatarStore.shared.picture(url), !Task.isCancelled else { return }
            loaded = (url, picture.image)
        }
    }
}
