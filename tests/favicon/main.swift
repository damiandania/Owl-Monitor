import Foundation
import AppKit

// Tests FaviconFetcher: reading the icon a page declares, choosing the best one, refusing anything off this
// machine, naming the stored file, and the whole download against a real local server that — like Next.js —
// serves an icon that exists nowhere on disk.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}
typealias F = FaviconFetcher
let base = URL(string: "http://localhost:3000/")!

// ── reading the page ──
let next = #"<head><link rel="icon" href="/icon?c2144753cc9a6d1f" type="image/png" sizes="32x32"/><link rel="apple-touch-icon" href="/apple-icon?efe6b125f143438e" type="image/png" sizes="180x180"/></head>"#
chk(F.iconLinks(inHTML: next).count == 2, "links: both declared icons found")
chk(F.bestIconURL(inHTML: next, base: base)?.absoluteString == "http://localhost:3000/apple-icon?efe6b125f143438e",
    "best: the larger declared size wins (180 over 32)", F.bestIconURL(inHTML: next, base: base)?.absoluteString ?? "nil")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="/a.png" sizes="16x16"><link rel="icon" href="/b.svg" type="image/svg+xml">"#, base: base)?.path == "/b.svg", "best: a scalable icon beats any bitmap")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="/f.ico"><link rel="icon" href="/g.ico">"#, base: base)?.path == "/f.ico", "best: equal scores keep the first in document order")
chk(F.bestIconURL(inHTML: #"<link href="/x.png" rel="shortcut icon">"#, base: base)?.path == "/x.png", "links: attribute order and 'shortcut icon' are handled")
chk(F.bestIconURL(inHTML: "<LINK REL='ICON' HREF='/up.png'>", base: base)?.path == "/up.png", "links: upper case and single quotes")
chk(F.bestIconURL(inHTML: #"<link rel="stylesheet" href="/a.css"><link rel="mask-icon" href="/m.svg">"#, base: base) == nil, "links: stylesheets and mask icons are not favicons")
chk(F.bestIconURL(inHTML: "<html><body>no icon</body></html>", base: base) == nil, "links: a page with none → nil")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="">"#, base: base) == nil, "links: an empty href is ignored")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="icons/f.png">"#, base: URL(string: "http://localhost:3000/docs/page")!)?.absoluteString == "http://localhost:3000/docs/icons/f.png",
    "resolve: a relative href resolves against the page")

// ── only localhost is ever contacted ──
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="https://cdn.example.com/f.png">"#, base: base) == nil, "safety: an icon on the internet is refused")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="//evil.example/f.png">"#, base: base) == nil, "safety: a protocol-relative remote icon is refused")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="http://localhost:4000/f.png">"#, base: base)?.port == 4000, "safety: another localhost port is fine")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="https://cdn.example.com/f.png"><link rel="icon" href="/local.png" sizes="16x16">"#, base: base)?.path == "/local.png",
    "safety: a remote icon is skipped, the local one still used")
chk(F.bestIconURL(inHTML: #"<link rel="icon" href="file:///etc/passwd">"#, base: base) == nil, "safety: file: URLs are refused")

// ── file names ──
let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
let u = URL(string: "http://localhost:3000/icon?abc")!
chk(F.fileExtension(contentType: "image/png", url: u, data: Data()) == "png", "ext: content-type png")
chk(F.fileExtension(contentType: "image/svg+xml; charset=utf-8", url: u, data: Data()) == "svg", "ext: content-type with parameters")
chk(F.fileExtension(contentType: "image/vnd.microsoft.icon", url: u, data: Data()) == "ico", "ext: ico mime")
chk(F.fileExtension(contentType: nil, url: URL(string: "http://localhost/a/logo.jpeg")!, data: Data()) == "jpg", "ext: from the URL when there is no type")
chk(F.fileExtension(contentType: "application/octet-stream", url: u, data: png) == "png", "ext: from the bytes (PNG signature)")
chk(F.fileExtension(contentType: "text/plain", url: u, data: Data("<?xml?><svg xmlns=''/>".utf8)) == "svg", "ext: from the bytes (svg markup)")
chk(F.fileExtension(contentType: "text/html", url: u, data: Data("<html>404</html>".utf8)) == nil, "ext: an HTML error page is not an icon")

// ── the cache ──
chk(F.cacheKey(forProjectPath: "/a/b") == F.cacheKey(forProjectPath: "/a/b") && F.cacheKey(forProjectPath: "/a/b") != F.cacheKey(forProjectPath: "/a/c"),
    "cache: stable per path, different between paths")
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("favicon-test-\(getpid())", isDirectory: true)
try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
chk(F.cachedFile(forProjectPath: "/p", in: tmp) == nil, "cache: nothing stored yet")
try? Data([1]).write(to: tmp.appendingPathComponent("\(F.cacheKey(forProjectPath: "/p")).png"))
chk(F.cachedFile(forProjectPath: "/p", in: tmp)?.pathExtension == "png", "cache: finds the stored file whatever its extension")
chk(F.cachedFile(forProjectPath: "/other", in: tmp) == nil, "cache: another project's icon is not returned")
F.removeCached(forProjectPath: "/p", in: tmp)
chk(F.cachedFile(forProjectPath: "/p", in: tmp) == nil, "cache: removal")

// ── the whole download, against a real server ──
// A real PNG (a 4×4 red square) built here, served by a throwaway HTTP server that — like Next.js — declares
// `<link rel="icon" href="/icon?hash">` for an icon that exists in no folder, and also serves an HTML error page
// for anything else.
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let realPNG = rep.representation(using: .png, properties: [:])!
let serverDir = tmp.appendingPathComponent("site", isDirectory: true)
try? FileManager.default.createDirectory(at: serverDir, withIntermediateDirectories: true)
try? realPNG.write(to: serverDir.appendingPathComponent("icon.png"))
try? #"<html><head><link rel="icon" href="/icon?abc123" type="image/png" sizes="32x32"></head><body>hi</body></html>"#
    .write(to: serverDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
try? "<html><body>not an image</body></html>".write(to: serverDir.appendingPathComponent("favicon.ico"), atomically: true, encoding: .utf8)
// `icon?abc123` must map to icon.png with an image Content-Type: a tiny handler script.
let script = """
import http.server, socketserver, sys, os
os.chdir(sys.argv[2])
class H(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith('/icon'):
            data = open('icon.png','rb').read()
            self.send_response(200); self.send_header('Content-Type','image/png'); self.send_header('Content-Length',str(len(data))); self.end_headers(); self.wfile.write(data)
        elif self.path == '/favicon.ico':
            data = b'<html>nope</html>'
            self.send_response(200); self.send_header('Content-Type','text/html'); self.send_header('Content-Length',str(len(data))); self.end_headers(); self.wfile.write(data)
        else:
            super().do_GET()
    def log_message(self, *a): pass
socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(('127.0.0.1', int(sys.argv[1])), H) as s: s.serve_forever()
"""
let scriptFile = tmp.appendingPathComponent("serve.py")
try? script.write(to: scriptFile, atomically: true, encoding: .utf8)
// An unused port: bind to 0, read it, release it.
func freePort() -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0); defer { close(fd) }
    var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    var out = sockaddr_in(); var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &out) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
    return Int(UInt16(bigEndian: out.sin_port))
}
let port = freePort()
let server = Process()
server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
server.arguments = [scriptFile.path, String(port), serverDir.path]
server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
try? server.run()
for _ in 0..<50 { if let _ = try? Data(contentsOf: URL(string: "http://127.0.0.1:\(port)/")!) { break }; usleep(100_000) }

let dest = tmp.appendingPathComponent("cache", isDirectory: true)
let stored = await F.fetch(port: port, projectPath: "/projects/xx99", into: dest)
chk(stored != nil, "fetch: downloads the icon the page declares", stored?.lastPathComponent ?? "nil")
chk(stored?.pathExtension == "png" && (stored.flatMap { try? Data(contentsOf: $0) }) == realPNG, "fetch: stores the exact bytes with the right extension")
chk(F.cachedFile(forProjectPath: "/projects/xx99", in: dest)?.lastPathComponent == stored?.lastPathComponent, "fetch: the cache then finds it")
chk(NSImage(contentsOf: stored!)?.isValid == true, "fetch: what was stored is a valid image")
let again = await F.fetch(port: port, projectPath: "/projects/xx99", into: dest)
chk(again?.lastPathComponent == stored?.lastPathComponent && (try? FileManager.default.contentsOfDirectory(atPath: dest.path))?.count == 1, "fetch: a second fetch replaces the file, never piles up")

// A page with no icon link falls back to /favicon.ico — here an HTML error page, which must NOT be stored.
try? "<html><head></head><body>none</body></html>".write(to: serverDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
let none = await F.fetch(port: port, projectPath: "/projects/plain", into: dest)
chk(none == nil && F.cachedFile(forProjectPath: "/projects/plain", in: dest) == nil, "fetch: no icon declared and a non-image /favicon.ico → nothing stored")
chk(await F.fetch(port: 1, projectPath: "/projects/down", into: dest) == nil, "fetch: nothing listening → nil, no crash")

server.terminate(); server.waitUntilExit()
try? FileManager.default.removeItem(at: tmp)

print(fail == 0 ? "ALL FAVICON TESTS PASSED" : "\(fail) FAVICON TEST(S) FAILED")
exit(Int32(fail))
