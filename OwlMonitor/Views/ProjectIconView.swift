import SwiftUI
import AppKit

/// Tells every icon on screen to look again when an icon has just been downloaded from a running server.
@MainActor
@Observable
final class FaviconStore {
    static let shared = FaviconStore()
    private(set) var revision = 0
    func bump() { revision += 1 }
}

/// Shows the project's favicon if one exists in the folder — or was downloaded from its running server — else
/// the framework's SF Symbol. The favicon is the project's own picture and keeps its colours; the symbol
/// takes whatever foreground its context gives it (the accent colour in the sidebar).
struct ProjectIconView: View {
    let project: Project
    var size: CGFloat = 20

    var body: some View {
        // Reading the revision makes this view redraw when an icon is downloaded (the lookup below is cached).
        let _ = FaviconStore.shared.revision
        if let image = Self.favicon(for: project.path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            // An icon box of a given size, not text: the symbol scales to fit it.
            Image(systemName: project.framework.symbolName)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.9, height: size * 0.9)
                .frame(width: size, height: size)
        }
    }

    private static var cache: [String: NSImage?] = [:]
    private static let candidates = [
        "public/favicon.ico", "public/favicon.png", "public/favicon-32x32.png",
        "public/favicon.svg", "public/apple-touch-icon.png",
        "app/favicon.ico", "src/favicon.ico", "static/favicon.ico",
        "assets/favicon.ico", "favicon.ico", "favicon.png",
        // Next.js App Router file conventions: `icon` / `apple-icon` (any of these extensions) in
        // the app directory ARE the favicon — there's no `favicon.*` file at all.
        "app/icon.svg", "app/icon.png", "app/icon.ico", "app/icon.jpg", "app/apple-icon.png",
        "src/app/icon.svg", "src/app/icon.png", "src/app/icon.ico", "src/app/icon.jpg",
        "src/app/apple-icon.png", "src/app/favicon.ico",
    ]

    private static var pathCache: [String: String?] = [:]

    /// The icon FILE inside the project folder: the first of `candidates`, in that order, that exists and loads
    /// as an image. A file in the project always wins over a downloaded one.
    static func projectFileIcon(for projectPath: String) -> String? {
        let fm = FileManager.default
        for relative in candidates {
            let path = projectPath + "/" + relative
            if fm.fileExists(atPath: path), let image = NSImage(contentsOfFile: path), image.isValid { return path }
        }
        return nil
    }

    /// The file this view shows as the project's icon: one in the project folder, else the icon downloaded from
    /// its running server (`FaviconFetcher`), else nil and the framework symbol is shown instead. Cached per
    /// project, shared with `favicon(for:)`, so the CLI's `status --json` (`iconPath`) and the window always agree.
    static func faviconPath(for projectPath: String) -> String? {
        if let cached = pathCache[projectPath] { return cached }
        var found = projectFileIcon(for: projectPath)
        if found == nil, let downloaded = FaviconFetcher.cachedFile(forProjectPath: projectPath),
           NSImage(contentsOf: downloaded)?.isValid == true {
            found = downloaded.path
        }
        pathCache[projectPath] = found
        return found
    }

    /// Forget what was looked up for a project, so the next lookup sees a newly downloaded (or removed) icon.
    static func forget(_ projectPath: String) {
        pathCache[projectPath] = nil
        cache[projectPath] = nil
    }

    static func favicon(for projectPath: String) -> NSImage? {
        if let cached = cache[projectPath] { return cached }
        let found = faviconPath(for: projectPath).flatMap { NSImage(contentsOfFile: $0) }
        cache[projectPath] = found
        return found
    }
}
