import AppKit

/// Images pasted (⌘V) or dropped on a terminal. A terminal can only receive text, so Dork saves the
/// image as a PNG and types its path; Claude Code attaches an image when its path is pasted.
///
/// Files live in `<Dork folder>/pasted-images` (0700, files 0600). Older than 7 days, or beyond the
/// newest 100, they are deleted on the next paste.
@MainActor
enum PastedImages {
    static let directory = TerminalConfigFile.directory.appendingPathComponent("pasted-images", isDirectory: true)
    static let maxFiles = 100
    static let maxAge: TimeInterval = 7 * 86_400

    /// True when the pasteboard has an image but no text and no files (a screenshot, a copied image).
    static func hasOnlyImage(_ pasteboard: NSPasteboard) -> Bool {
        let types = pasteboard.types ?? []
        guard !types.contains(.string), !types.contains(.fileURL) else { return false }
        return types.contains(.png) || types.contains(.tiff)
    }

    /// Saves the pasteboard's image as a PNG and returns its file, or nil if there is none.
    static func save(from pasteboard: NSPasteboard) -> URL? {
        let data: Data? = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff).flatMap { tiff in
            NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        }
        guard let data else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let stamp = Self.formatter.string(from: Date())
            var url = directory.appendingPathComponent("image-\(stamp).png")
            var counter = 2
            while fm.fileExists(atPath: url.path) {
                url = directory.appendingPathComponent("image-\(stamp)-\(counter).png")
                counter += 1
            }
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            prune()
            return url
        } catch {
            NSLog("Dork: could not save pasted image: \(error)")
            return nil
        }
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()

    /// Keeps the newest `maxFiles`, none older than `maxAge`.
    private static func prune() {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = items.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for (index, (url, date)) in dated.enumerated() where index >= maxFiles || date < cutoff {
            try? fm.removeItem(at: url)
        }
    }
}
