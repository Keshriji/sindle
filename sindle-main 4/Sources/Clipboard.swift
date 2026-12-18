import SwiftUI
import AppKit
import CryptoKit

/// What a clipboard entry is. `all` is only a tab, never the kind of an entry.
enum ClipKind: CaseIterable, Identifiable {
    case all, text, image, video, script, file
    var id: Self { self }
    /// The tabs along the top of the clipboard page ("file" entries only show under All).
    static var tabs: [ClipKind] { [.all, .text, .image, .video, .script] }
    var title: String {
        switch self {
        case .all: return "All"; case .text: return "Text"; case .image: return "Images"
        case .video: return "Video"; case .script: return "Scripts"; case .file: return "Files"
        }
    }
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"; case .text: return "text.alignleft"; case .image: return "photo"
        case .video: return "play.rectangle.fill"; case .script: return "chevron.left.forwardslash.chevron.right"
        case .file: return "doc"
        }
    }
}

struct ClipItem: Identifiable {
    let id = UUID()
    var kind: ClipKind
    var text: String? = nil
    var image: NSImage? = nil
    var url: URL? = nil
    var date = Date()
    /// Used to spot the same thing being copied twice.
    var signature: String
}

/// Watches the system clipboard and keeps the last items, sorted into text, images, video and scripts.
/// Kept in memory only (never written to disk), and entries a password manager marks as concealed are skipped.
final class ClipboardStore: ObservableObject {
    @Published var items: [ClipItem] = []
    private var last = NSPasteboard.general.changeCount
    private var timer: Timer?
    private let limit = 40

    private static let videoExt: Set<String> = ["mov", "mp4", "m4v", "mkv", "avi", "webm", "mpg", "mpeg", "wmv", "flv"]
    private static let imageExt: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "tif", "bmp", "webp", "svg"]
    private static let scriptExt: Set<String> = ["sh", "zsh", "bash", "py", "js", "ts", "jsx", "tsx", "swift", "rb", "pl", "php",
                                                 "ps1", "bat", "cmd", "go", "rs", "java", "kt", "c", "cpp", "h", "cs", "lua",
                                                 "sql", "applescript", "scpt", "json", "yml", "yaml", "css", "html"]

    func start() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != last else { return }
        last = pb.changeCount
        let types = pb.types?.map(\.rawValue) ?? []
        if types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType") { return }
        guard let item = read(pb) else { return }
        items.removeAll { $0.signature == item.signature }
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }

    private func read(_ pb: NSPasteboard) -> ClipItem? {
        // Files copied in Finder
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let u = urls.first {
            let ext = u.pathExtension.lowercased()
            let sig = "file:" + (urls.first?.path ?? "")
            if Self.videoExt.contains(ext) { return ClipItem(kind: .video, url: u, signature: sig) }
            if Self.imageExt.contains(ext), let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
               (attrs[.size] as? Int ?? 0) <= 20_000_000, let img = NSImage(contentsOf: u) { return ClipItem(kind: .image, image: img, url: u, signature: sig) }
            if Self.scriptExt.contains(ext) { return ClipItem(kind: .script, url: u, signature: sig) }
            return ClipItem(kind: .file, url: u, signature: sig)
        }
        // A screenshot or a copied picture
        if let tiff = pb.data(forType: .tiff), let img = NSImage(data: tiff), pb.string(forType: .string) == nil, tiff.count <= 20_000_000 {
            let hash = SHA256.hash(data: tiff).map { String(format: "%02x", $0) }.joined()
            let sig = "img:\(hash):\(Int(img.size.width))x\(Int(img.size.height))"
            return ClipItem(kind: .image, image: img, signature: sig)
        }
        // Text, or code
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let text = String(s.prefix(6000))
            return ClipItem(kind: Self.looksLikeCode(text) ? .script : .text, text: text, signature: "txt:" + text)
        }
        return nil
    }

    /// A rough guess: a shebang, or several code-like markers in more than one line.
    static func looksLikeCode(_ s: String) -> Bool {
        if s.hasPrefix("#!") || s.hasPrefix("<?php") { return true }
        guard s.contains("\n") else { return false }
        let marks = ["func ", "def ", "import ", "#include", "=> ", "console.", "let ", "var ", "const ", "class ", "return ",
                     "};", "){", ") {", "SELECT ", "if (", "for (", "while (", "print(", "echo ", "sudo ", "git ", "npm ", "pip ", "cd "]
        let hits = marks.filter { s.contains($0) }.count
        let punct = s.filter { "{}();=<>[]".contains($0) }.count
        return hits >= 2 || (hits >= 1 && punct * 12 > s.count)
    }

    func list(_ kind: ClipKind) -> [ClipItem] { kind == .all ? items : items.filter { $0.kind == kind } }
    func remove(_ item: ClipItem) { items.removeAll { $0.id == item.id } }
    func clear(_ kind: ClipKind) { if kind == .all { items.removeAll() } else { items.removeAll { $0.kind == kind } } }

    /// Puts an entry back on the clipboard (and does not log it again as something new).
    func copy(_ item: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let u = item.url { pb.writeObjects([u as NSURL]) }
        else if let img = item.image { pb.writeObjects([img]) }
        else if let t = item.text { pb.setString(t, forType: .string) }
        last = pb.changeCount
        if let i = items.firstIndex(where: { $0.id == item.id }) { items.insert(items.remove(at: i), at: 0) }
    }
}

/// Clipboard history with tabs: All, Text, Images, Video, Scripts. Tap an entry to copy it again.
struct ClipboardPage: View {
    @ObservedObject var clip: ClipboardStore
    var compact = false
    @State private var tab = ClipKind.all
    @State private var copied: UUID?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(ClipKind.tabs) { k in
                    Button { withAnimation(.easeOut(duration: 0.15)) { tab = k } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: k.icon).font(.system(size: 9, weight: .semibold))
                            if !compact || tab == k { Text(k.title).font(.system(size: 9, weight: .medium)).lineLimit(1) }
                        }
                        .foregroundStyle(.white.opacity(tab == k ? 1 : 0.6))
                        .padding(.horizontal, 7).frame(height: 20)
                        .background(Capsule().fill(.white.opacity(tab == k ? 0.25 : 0.08)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                if !clip.list(tab).isEmpty {
                    Button { clip.clear(tab) } label: {
                        Image(systemName: "trash").font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                    }.buttonStyle(.plain).help("Clear \(tab.title.lowercased())")
                }
            }
            let shown = clip.list(tab)
            if shown.isEmpty {
                Text(tab == .all ? "Copy something and it shows up here" : "No \(tab.title.lowercased()) copied yet")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(shown) { item in card(item) }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func card(_ item: ClipItem) -> some View {
        Button {
            clip.copy(item)
            copied = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if copied == item.id { copied = nil } }
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.10))
                content(item)
                if copied == item.id {
                    RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.55))
                    Label("Copied", systemImage: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: compact ? 92 : 112, height: compact ? 54 : 58)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(PressScale())
        .onDrag {
            if let u = item.url { return NSItemProvider(object: u as NSURL) }
            if let img = item.image { return NSItemProvider(object: img) }
            return NSItemProvider(object: (item.text ?? "") as NSString)
        }
        .contextMenu {
            Button("Copy again") { clip.copy(item) }
            if let u = item.url { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Button("Delete") { clip.remove(item) }
        }
    }

    @ViewBuilder private func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let img = item.image {
                Image(nsImage: img).resizable().scaledToFill()
                    .frame(width: compact ? 92 : 112, height: compact ? 54 : 58).clipped()
            }
        case .video, .file:
            VStack(spacing: 2) {
                if let u = item.url { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 24, height: 24) }
                Text(item.url?.lastPathComponent ?? "").font(.system(size: 8)).foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1).padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if item.kind == .video {
                Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(.white.opacity(0.8)).padding(4)
            }
        case .script:
            Text(item.text ?? item.url?.lastPathComponent ?? "")
                .font(.system(size: 8, design: .monospaced)).foregroundStyle(.green.opacity(0.9))
                .lineLimit(4).multilineTextAlignment(.leading).padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            Text(item.text ?? "").font(.system(size: 10)).foregroundStyle(.white.opacity(0.92))
                .lineLimit(4).multilineTextAlignment(.leading).padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
