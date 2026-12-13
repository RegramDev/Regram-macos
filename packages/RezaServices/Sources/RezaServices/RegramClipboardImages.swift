import AppKit
import RezaCore
import ImageIO
import UniformTypeIdentifiers

public enum RegramClipboardImages {
    private static let photoFilenamePrefix = "regram-clipboard-photo-"
    public struct ImageBytes {
        public let data: Data
        public let type: String
        public let fileExtension: String
    }

    public struct Snapshot {
        public let urls: [URL]
        public let containsImage: Bool
        public var asMedia: Bool { true }
    }

    public static func imageBytes(_ data: Data) -> ImageBytes? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0, let type = CGImageSourceGetType(source) else { return nil }
        let ext: String
        if #available(macOS 11.0, *), let value = UTType(type as String)?.preferredFilenameExtension { ext = value }
        else { ext = ["public.png": "png", "public.jpeg": "jpg", "public.tiff": "tiff", "com.compuserve.gif": "gif", "public.heic": "heic", "public.heif": "heif", "org.webmproject.webp": "webp"][type as String] ?? "image" }
        return ImageBytes(data: data, type: type as String, fileExtension: ext)
    }

    public static func losslessPNG(_ image: NSImage) -> ImageBytes? {
        let bitmap = image.representations.compactMap { $0 as? NSBitmapImageRep }.max { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }
        guard let cgImage = bitmap?.cgImage ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return imageBytes(data as Data)
    }

    private static let temporaryDirectoryPrefix = "regram-clipboard-"
    public static let temporaryLifetime: TimeInterval = 3600

    public static func cleanupStaleTemporaryFiles(olderThan age: TimeInterval = temporaryLifetime) {
        let tempDir = FileManager.default.temporaryDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for item in items where item.lastPathComponent.hasPrefix(temporaryDirectoryPrefix) {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if age <= 0 || modified < cutoff {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    private static func isOwnedTemporaryURL(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        return parent.lastPathComponent.hasPrefix(temporaryDirectoryPrefix) && parent.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL
    }

    public static func temporaryFile(_ image: ImageBytes) throws -> URL {
        cleanupStaleTemporaryFiles()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(temporaryDirectoryPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Image." + image.fileExtension)
        do { try image.data.write(to: url, options: .atomic) }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
        return url
    }

    public static func snapshot(urls: [URL]) -> Snapshot {
        Snapshot(urls: urls, containsImage: urls.contains { imageSource($0) != nil })
    }

    private static func imageSource(_ url: URL) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0, CGImageSourceGetType(source) != nil else { return nil }
        return source
    }

    public static func canSendAsPhoto(_ url: URL) -> Bool {
        guard let source = imageSource(url), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return false }
        return width >= 40 && height >= 40 && width <= height * 10 && height <= width * 10
    }

    public static func isPreparedPhoto(path: String) -> Bool {
        RGMediaPolicy.isPastedPhoto(path: path) || URL(fileURLWithPath: path).lastPathComponent.hasPrefix(photoFilenamePrefix)
    }

    public static func displayFileName(for path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if name.hasPrefix(RGMediaPolicy.pastedPhotoFilenamePrefix) {
            let stripped = String(name.dropFirst(RGMediaPolicy.pastedPhotoFilenamePrefix.count))
            return stripped.isEmpty ? name : stripped
        }
        if name.hasPrefix(photoFilenamePrefix) {
            let stripped = String(name.dropFirst(photoFilenamePrefix.count))
            return stripped.isEmpty ? name : stripped
        }
        return name
    }

    public static func preparingPhotos(_ snapshot: Snapshot, originalQuality: Bool = true) throws -> Snapshot {
        let prefix = originalQuality ? RGMediaPolicy.pastedPhotoFilenamePrefix : photoFilenamePrefix
        var urls: [URL] = []
        var createdDirectories: [URL] = []
        var supersededDirectories: [URL] = []
        do {
            for url in snapshot.urls {
                if imageSource(url) != nil {
                    if url.lastPathComponent.hasPrefix(prefix) { urls.append(url); continue }
                    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard let image = imageBytes(bytes) else { throw CocoaError(.fileReadCorruptFile) }
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(temporaryDirectoryPrefix + UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    createdDirectories.append(directory)
                    let baseName: String
                    if isOwnedTemporaryURL(url) {
                        baseName = "Image." + image.fileExtension
                    } else {
                        let original = displayFileName(for: url.path)
                        if original.isEmpty {
                            baseName = "Image." + image.fileExtension
                        } else {
                            let originalURL = URL(fileURLWithPath: original)
                            let ext = originalURL.pathExtension.lowercased()
                            let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tiff", "tif", "gif", "heic", "heif", "webp"]
                            if !ext.isEmpty, imageExtensions.contains(ext) {
                                baseName = original
                            } else {
                                let stem = originalURL.deletingPathExtension().lastPathComponent
                                baseName = (stem.isEmpty ? "Image" : stem) + "." + image.fileExtension
                            }
                        }
                    }
                    let target = directory.appendingPathComponent(prefix + baseName)
                    try bytes.write(to: target, options: .atomic)
                    if isOwnedTemporaryURL(url), isPreparedPhoto(path: url.path) {
                        supersededDirectories.append(url.deletingLastPathComponent())
                    }
                    urls.append(target)
                } else { urls.append(url) }
            }
        } catch {
            for directory in createdDirectories { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
        for directory in supersededDirectories { try? FileManager.default.removeItem(at: directory) }
        return Snapshot(urls: urls, containsImage: snapshot.containsImage)
    }

    public static func snapshot(from pasteboard: NSPasteboard) -> Snapshot? {
        let items = pasteboard.pasteboardItems ?? []
        if items.first?.types.contains(.init("com.microsoft.appbundleid")) == true { return nil }
        let files = items.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }.filter { $0.isFileURL }
        if !files.isEmpty { return snapshot(urls: files) }
        var urls: [URL] = []
        let types: [NSPasteboard.PasteboardType] = [.init("com.compuserve.gif"), .init("org.webmproject.webp"), .init("public.heic"), .init("public.heif"), .init("public.jpeg"), .png, .tiff]
        for item in items {
            for type in types {
                if let data = item.data(forType: type), let bytes = imageBytes(data), let url = try? temporaryFile(bytes) { urls.append(url); break }
            }
        }
        if !urls.isEmpty { return Snapshot(urls: urls, containsImage: true) }
        guard let image = (pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.first,
              !image.representations.contains(where: { $0 is NSPDFImageRep }), let bytes = losslessPNG(image), let url = try? temporaryFile(bytes) else { return nil }
        return Snapshot(urls: [url], containsImage: true)
    }

    @discardableResult public static func copyOriginalImage(data: Data, to pasteboard: NSPasteboard) -> Bool {
        guard let bytes = imageBytes(data), let url = try? temporaryFile(bytes) else { return false }
        let directory = url.deletingLastPathComponent()
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType: .fileURL), item.setData(bytes.data, forType: .init(bytes.type)) else {
            try? FileManager.default.removeItem(at: directory)
            return false
        }
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects([item])
        if !ok { try? FileManager.default.removeItem(at: directory) }
        return ok
    }

    @discardableResult public static func copyOriginalImage(path: String, to pasteboard: NSPasteboard) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return false }
        return copyOriginalImage(data: data, to: pasteboard)
    }
}
