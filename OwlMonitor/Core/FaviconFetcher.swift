import Foundation
import AppKit

/// Gets a project's icon from its RUNNING server when there is no icon file to find on disk.
///
/// Plenty of frameworks don't keep the favicon as a file: Next.js generates `app/icon.tsx` into a PNG when
/// the page is served, and some sites point `<link rel="icon">` at an asset that isn't in `public/`. The
/// folder then has nothing for Owl Monitor to show — but the page does declare an icon, so once the server
/// is up this reads that declaration, downloads the icon and keeps it, so the project keeps its icon with
/// the server stopped.
///
/// Only `localhost` is ever contacted: an icon the page takes from somewhere else on the internet is
/// skipped, not fetched. A file in the project always wins over a downloaded one (see `ProjectIconView`).
enum FaviconFetcher {
    /// One `<link>` tag's attributes that matter for icons.
    struct Link: Equatable {
        let rel: [String]
        let href: String
        let sizes: String?
        let type: String?
    }

    // MARK: - Reading the page (pure)

    /// Every `<link>` in `html` that declares an icon (`icon`, `shortcut icon`, `apple-touch-icon`…), in document order.
    static func iconLinks(inHTML html: String) -> [Link] {
        var links: [Link] = []
        for tag in html.matches(of: /<link\b[^>]*>/.ignoresCase()) {
            var attributes: [String: String] = [:]
            for a in tag.output.matches(of: /([a-zA-Z][a-zA-Z0-9:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/) {
                attributes[a.output.1.lowercased()] = String(a.output.2 ?? a.output.3 ?? "")
            }
            guard let href = attributes["href"], !href.isEmpty else { continue }
            let rel = (attributes["rel"] ?? "").lowercased().split(separator: " ").map(String.init)
            let isIcon = rel.contains { $0 == "icon" || $0.hasPrefix("apple-touch-icon") }
            guard isIcon, !rel.contains("mask-icon") else { continue }
            links.append(Link(rel: rel, href: href, sizes: attributes["sizes"], type: attributes["type"]))
        }
        return links
    }

    /// How good a candidate is: a scalable icon beats any bitmap; otherwise the largest declared size wins; a
    /// link that declares no size counts as a small favicon.
    static func score(_ link: Link) -> Int {
        let sizes = (link.sizes ?? "").lowercased()
        let type = (link.type ?? "").lowercased()
        if sizes == "any" || type.contains("svg") || link.href.lowercased().split(separator: "?").first?.hasSuffix(".svg") == true { return 10_000 }
        let largest = sizes.split(separator: " ").compactMap { size -> Int? in
            let parts = size.split(separator: "x").compactMap { Int($0) }
            return parts.max()
        }.max()
        return largest ?? 16
    }

    /// The icon `html` declares that is worth downloading, as an absolute `localhost` URL — or nil. Anything not
    /// on this machine is refused.
    static func bestIconURL(inHTML html: String, base: URL) -> URL? {
        let local: Set<String> = ["localhost", "127.0.0.1", "::1"]
        let candidates: [(url: URL, score: Int)] = iconLinks(inHTML: html).compactMap { link in
            guard let url = URL(string: link.href, relativeTo: base)?.absoluteURL,
                  let scheme = url.scheme, ["http", "https"].contains(scheme),
                  let host = url.host, local.contains(host) else { return nil }
            return (url, score(link))
        }
        // `max` keeps the FIRST of equal scores' leader only if we scan manually: do it explicitly.
        var best: (url: URL, score: Int)?
        for c in candidates where best == nil || c.score > best!.score { best = c }
        return best?.url
    }

    /// The file extension for downloaded icon bytes: from the Content-Type, else the URL, else the bytes themselves.
    static func fileExtension(contentType: String?, url: URL, data: Data) -> String? {
        let type = (contentType ?? "").lowercased().split(separator: ";").first.map(String.init) ?? ""
        switch type {
        case "image/png": return "png"
        case "image/svg+xml": return "svg"
        case "image/x-icon", "image/vnd.microsoft.icon", "image/ico": return "ico"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        default: break
        }
        let ext = url.pathExtension.lowercased()
        if ["png", "svg", "ico", "jpg", "jpeg", "gif", "webp"].contains(ext) { return ext == "jpeg" ? "jpg" : ext }
        let head = [UInt8](data.prefix(8))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if head.starts(with: [0x00, 0x00, 0x01, 0x00]) { return "ico" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if head.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        let text = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
        if text.contains("<svg") { return "svg" }
        return nil
    }

    // MARK: - The cache

    /// `~/Library/Application Support/OwlMonitor/icons` — one file per project.
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OwlMonitor/icons", isDirectory: true)
    }

    /// A stable file name for a project path (FNV-1a), so two projects never share a file and a rename of the
    /// project doesn't matter.
    static func cacheKey(forProjectPath path: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in path.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    /// The downloaded icon for this project, if there is one.
    static func cachedFile(forProjectPath path: String, in dir: URL = directory) -> URL? {
        let key = cacheKey(forProjectPath: path)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == key }
    }

    static func removeCached(forProjectPath path: String, in dir: URL = directory) {
        if let file = cachedFile(forProjectPath: path, in: dir) { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: - Downloading

    /// Largest icon accepted (an icon, not a photo).
    static let maxBytes = 2_000_000

    /// Read the page the server on `port` serves, download the icon it declares and store it for
    /// `projectPath`. Returns the stored file, or nil if the page declares no usable icon (or anything fails —
    /// this is cosmetic and never throws).
    static func fetch(port: Int, projectPath: String, into dir: URL = directory) async -> URL? {
        guard let base = URL(string: "http://localhost:\(port)/") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        // The page's own declaration first, `/favicon.ico` as the last resort.
        var candidates: [URL] = []
        if let (data, response) = try? await session.data(from: base),
           let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
            let html = String(decoding: data.prefix(262_144), as: UTF8.self)
            if let declared = bestIconURL(inHTML: html, base: base) { candidates.append(declared) }
        }
        if let fallback = URL(string: "/favicon.ico", relativeTo: base)?.absoluteURL { candidates.append(fallback) }

        for url in candidates {
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  !data.isEmpty, data.count <= maxBytes,
                  let ext = fileExtension(contentType: http.value(forHTTPHeaderField: "Content-Type"), url: url, data: data),
                  NSImage(data: data)?.isValid == true else { continue }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                removeCached(forProjectPath: projectPath, in: dir)
                let file = dir.appendingPathComponent("\(cacheKey(forProjectPath: projectPath)).\(ext)")
                try data.write(to: file, options: .atomic)
                return file
            } catch { continue }
        }
        return nil
    }
}
