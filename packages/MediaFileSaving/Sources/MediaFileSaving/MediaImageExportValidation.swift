import Foundation
import Postbox
import TelegramCore

public enum MediaImageFormat: String, Equatable, CaseIterable {
    case jpeg
    case png
    case gif
    case webp
    case heic
    case avif
    case bmp
    case tiff

    public var preferredExtension: String {
        switch self {
        case .jpeg:
            return "jpg"
        case .png:
            return "png"
        case .gif:
            return "gif"
        case .webp:
            return "webp"
        case .heic:
            return "heic"
        case .avif:
            return "avif"
        case .bmp:
            return "bmp"
        case .tiff:
            return "tiff"
        }
    }

    public var validExtensions: Set<String> {
        switch self {
        case .jpeg:
            return ["jpg", "jpeg", "jpe", "jfif"]
        case .png:
            return ["png"]
        case .gif:
            return ["gif"]
        case .webp:
            return ["webp"]
        case .heic:
            return ["heic", "heif", "heix", "hevc", "hevx"]
        case .avif:
            return ["avif"]
        case .bmp:
            return ["bmp"]
        case .tiff:
            return ["tif", "tiff"]
        }
    }

    public static let allKnownImageExtensions: Set<String> = {
        var result = Set<String>()
        for format in MediaImageFormat.allCases {
            result.formUnion(format.validExtensions)
        }
        return result
    }()
}

public enum MediaExportValidationError: LocalizedError, Equatable {
    case missingSource
    case emptyOutput
    case encryptedOutput
    case invalidImageHeader
    case destinationChanged

    public var errorDescription: String? {
        switch self {
        case .missingSource:
            return "Source media file is missing."
        case .emptyOutput:
            return "Exported file is empty."
        case .encryptedOutput:
            return "Exported media could not be decrypted."
        case .invalidImageHeader:
            return "Exported file is not a valid image."
        case .destinationChanged:
            return "Destination file changed during export."
        }
    }
}

public enum MediaImageExportValidation {
    public static let encryptedHeaderMagic: [UInt8] = [0x54, 0x47, 0x4D, 0x42, 0x45, 0x4E, 0x43, 0x31]

    private static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let gif87aMagic: [UInt8] = [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]
    private static let gif89aMagic: [UInt8] = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]
    private static let riffMagic: [UInt8] = [0x52, 0x49, 0x46, 0x46]
    private static let webpMagic: [UInt8] = [0x57, 0x45, 0x42, 0x50]
    private static let ftypMagic: [UInt8] = [0x66, 0x74, 0x79, 0x70]
    private static let avifBrands: Set<String> = ["avif", "avis"]
    private static let heicBrands: Set<String> = ["heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs", "mif1", "msf1"]

    public static func resolveSourcePath(_ path: String) -> String {
        guard !path.isEmpty else {
            return path
        }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    public static func isEncryptedHeader(_ data: Data) -> Bool {
        let bytes = Array(data.prefix(encryptedHeaderMagic.count))
        return bytes == encryptedHeaderMagic
    }

    public static func detectImageFormat(from data: Data) -> MediaImageFormat? {
        guard !data.isEmpty, !isEncryptedHeader(data) else {
            return nil
        }
        let bytes = Array(data.prefix(64))
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return .jpeg
        }
        if bytes.count >= pngMagic.count && Array(bytes[0..<pngMagic.count]) == pngMagic {
            return .png
        }
        if bytes.count >= 6 {
            let prefix6 = Array(bytes[0..<6])
            if prefix6 == gif87aMagic || prefix6 == gif89aMagic {
                return .gif
            }
        }
        if bytes.count >= 12 && Array(bytes[0..<4]) == riffMagic && Array(bytes[8..<12]) == webpMagic {
            return .webp
        }
        if bytes.count >= 12 && Array(bytes[4..<8]) == ftypMagic {
            var brands: [String] = []
            if let major = asciiFourCC(bytes, offset: 8) {
                brands.append(major)
            }
            let declaredBoxSize = (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
            let scanLimit = declaredBoxSize >= 16 ? min(declaredBoxSize, bytes.count) : bytes.count
            var offset = 16
            while offset + 4 <= scanLimit {
                if let compatible = asciiFourCC(bytes, offset: offset) {
                    brands.append(compatible)
                }
                offset += 4
            }
            if brands.contains(where: { avifBrands.contains($0) }) {
                return .avif
            }
            if brands.contains(where: { heicBrands.contains($0) }) {
                return .heic
            }
        }
        if bytes.count >= 4 {
            let littleEndianTiff = bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00
            let bigEndianTiff = bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A
            if littleEndianTiff || bigEndianTiff {
                return .tiff
            }
        }
        if bytes.count >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D {
            return .bmp
        }
        return nil
    }

    private static func asciiFourCC(_ bytes: [UInt8], offset: Int) -> String? {
        guard offset >= 0, offset + 4 <= bytes.count else {
            return nil
        }
        return String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii)?.lowercased()
    }

    public static func readHeaderBytes(atPath path: String, limit: Int = 64) -> Data? {
        let resolvedPath = resolveSourcePath(path)
        guard !resolvedPath.isEmpty else {
            return nil
        }
        if let decrypted = MediaBoxContent.read(path: resolvedPath, offset: 0, count: Int64(limit)), !decrypted.isEmpty {
            return decrypted
        }
        return readPlainHeaderBytes(atPath: resolvedPath, limit: limit)
    }

    public static func readPlainHeaderBytes(atPath path: String, limit: Int = 64) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        defer {
            handle.closeFile()
        }
        return handle.readData(ofLength: limit)
    }

    public static func preferredImageExtension(atPath path: String, fallback: String = "jpg") -> String {
        if let header = readHeaderBytes(atPath: path, limit: 64),
           let format = detectImageFormat(from: header) {
            return format.preferredExtension
        }
        return fallback
    }

    public static func preferredImageRepresentation(for image: TelegramMediaImage) -> TelegramMediaImageRepresentation? {
        let largestByArea = image.representations.max(by: { lhs, rhs in
            Int64(lhs.dimensions.width) * Int64(lhs.dimensions.height) < Int64(rhs.dimensions.width) * Int64(rhs.dimensions.height)
        })
        return largestByArea ?? largestImageRepresentation(image.representations)
    }

    public static func normalizeImageDestinationURL(_ destinationURL: URL, detectedFormat: MediaImageFormat?, destinationExisted: Bool) -> URL {
        guard !destinationExisted, let format = detectedFormat else {
            return destinationURL
        }
        let currentExt = destinationURL.pathExtension.lowercased()
        if format.validExtensions.contains(currentExt) {
            return destinationURL
        }
        guard currentExt.isEmpty || MediaImageFormat.allKnownImageExtensions.contains(currentExt) else {
            return destinationURL
        }
        let candidate: URL
        if currentExt.isEmpty {
            candidate = destinationURL.appendingPathExtension(format.preferredExtension)
        } else {
            candidate = destinationURL.deletingPathExtension().appendingPathExtension(format.preferredExtension)
        }
        if FileManager.default.fileExists(atPath: candidate.path) {
            return destinationURL
        }
        return candidate
    }

    @discardableResult
    public static func validateExportedFile(at url: URL, requireImageHeader: Bool) throws -> MediaImageFormat? {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw MediaExportValidationError.missingSource
        }
        if isDirectory.boolValue {
            return nil
        }
        let attributes = try manager.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            throw MediaExportValidationError.emptyOutput
        }
        guard let header = readPlainHeaderBytes(atPath: url.path, limit: 64), !header.isEmpty else {
            throw MediaExportValidationError.emptyOutput
        }
        guard !isEncryptedHeader(header) else {
            throw MediaExportValidationError.encryptedOutput
        }
        let format = detectImageFormat(from: header)
        if requireImageHeader && format == nil {
            throw MediaExportValidationError.invalidImageHeader
        }
        return format
    }

    public static func makeStagingDirectory(for destinationURL: URL) throws -> URL {
        let manager = FileManager.default
        if let replacement = try? manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destinationURL, create: true) {
            return replacement
        }
        let parent = destinationURL.deletingLastPathComponent()
        let sibling = parent.appendingPathComponent(".reza-export-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: sibling, withIntermediateDirectories: true, attributes: nil)
        return sibling
    }

    @discardableResult
    public static func atomicCopyResolvedItem(
        from sourcePath: String,
        to destinationURL: URL,
        requireImageHeader: Bool = false,
        normalizeImageExtension: Bool = false,
        verifyDestinationUnchanged: (() throws -> Void)? = nil,
        destinationExisted: Bool? = nil
    ) throws -> URL {
        let resolvedSource = URL(fileURLWithPath: resolveSourcePath(sourcePath))
        let manager = FileManager.default
        guard manager.fileExists(atPath: resolvedSource.path) else {
            throw MediaExportValidationError.missingSource
        }
        if resolvedSource.standardizedFileURL == destinationURL.standardizedFileURL {
            _ = try validateExportedFile(at: destinationURL, requireImageHeader: requireImageHeader)
            return destinationURL
        }
        let stagingDirectory = try makeStagingDirectory(for: destinationURL)
        defer {
            try? manager.removeItem(at: stagingDirectory)
        }
        let temporary = stagingDirectory.appendingPathComponent(destinationURL.lastPathComponent)
        try MediaBoxContent.copyItem(atPath: resolvedSource.path, toPath: temporary.path)
        let detectedFormat = try validateExportedFile(at: temporary, requireImageHeader: requireImageHeader)
        try verifyDestinationUnchanged?()
        let existed = destinationExisted ?? ((try? manager.attributesOfItem(atPath: destinationURL.path)) != nil)
        let finalURL = normalizeImageExtension
            ? normalizeImageDestinationURL(destinationURL, detectedFormat: detectedFormat, destinationExisted: existed)
            : destinationURL
        if existed && finalURL.standardizedFileURL == destinationURL.standardizedFileURL {
            _ = try manager.replaceItemAt(finalURL, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: finalURL)
        }
        FileQuarantine.mark(finalURL.path)
        return finalURL
    }
}
